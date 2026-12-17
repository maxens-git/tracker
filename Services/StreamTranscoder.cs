using System.Collections.Concurrent;
using System.Diagnostics;
using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.AspNetCore.Http.Features;
using Tracker.ModelsDTO;

namespace Tracker.Services;

/// <summary>
/// Lecture web via ffmpeg : les navigateurs ne savent lire ni le MKV, ni l'AC3/E-AC3/DTS, ni le HEVC,
/// et n'exposent pas les pistes audio/sous-titres d'un fichier. Le serveur analyse le fichier (ffprobe),
/// puis le renvoie en MP4 fragmenté : vidéo copiée quand c'est du H.264 8 bits (sinon transcodée),
/// piste audio choisie convertie en AAC, et sous-titres texte extraits au fil de l'eau en WebVTT.
///
/// Le lien direct AllDebrid n'est jamais accepté depuis le client : <see cref="Register"/> l'enregistre
/// côté serveur au moment de la résolution et le client ne manipule qu'un identifiant opaque.
/// </summary>
public sealed partial class StreamTranscoder : IDisposable
{
    /// <summary>Session inconnue ou expirée (serveur redémarré, inactivité prolongée).</summary>
    public class SessionNotFoundException() : Exception("Session de lecture expirée : relancez la lecture.");

    private static readonly TimeSpan SessionIdleTimeout = TimeSpan.FromHours(8);
    private static readonly TimeSpan ProbeTimeout = TimeSpan.FromSeconds(45);
    private static readonly HashSet<string> TextSubtitleCodecs = new(StringComparer.OrdinalIgnoreCase)
    {
        "subrip", "srt", "ass", "ssa", "webvtt", "mov_text", "text",
    };

    private readonly ConcurrentDictionary<string, StreamSession> sessions = new();
    private readonly string ffmpegPath;
    private readonly string ffprobePath;
    private readonly string workRoot;
    private readonly ILogger<StreamTranscoder> logger;
    private readonly Timer cleanupTimer;
    private readonly Lazy<bool> hasZscale;
    private readonly string vaapiDevice;
    private readonly object hardwareLock = new();
    private Task<TranscodeHardwareDto>? hardwareStatus;

    public const string DefaultVaapiDevice = "/dev/dri/renderD128";

    /// <summary>Traitement de la vidéo : copiée telle quelle, ou transcodée en H.264 par le processeur ou l'iGPU.</summary>
    public enum VideoEncoder { Copy, Cpu, Vaapi }

    /// <summary>Réglages de transcodage choisis dans l'app (table Settings).</summary>
    public record TranscodeOptions(bool PreferHardware, int MaxWidth)
    {
        public static TranscodeOptions Default { get; } = new(false, 1920);

        public static TranscodeOptions From(string? hardware, string? maxResolution) =>
            new(hardware == "vaapi", maxResolution == "2160p" ? 3840 : 1920);
    }

    public StreamTranscoder(IConfiguration configuration, ILogger<StreamTranscoder> logger)
    {
        this.logger = logger;
        ffmpegPath = configuration["Ffmpeg:Path"] ?? "ffmpeg";
        ffprobePath = configuration["Ffmpeg:ProbePath"] ?? "ffprobe";
        vaapiDevice = configuration["Ffmpeg:VaapiDevice"] ?? DefaultVaapiDevice;
        workRoot = Path.Combine(Path.GetTempPath(), "tracker-stream");
        TryDeleteDirectory(workRoot);
        cleanupTimer = new Timer(_ => Cleanup(), null, TimeSpan.FromMinutes(15), TimeSpan.FromMinutes(15));
        hasZscale = new Lazy<bool>(DetectZscale);
    }

    // ── Sessions ─────────────────────────────────────────────────────────────

    /// <summary>Enregistre un lien direct et renvoie l'identifiant opaque à utiliser côté client.</summary>
    public string Register(string directLink, string fileName)
    {
        foreach ((string existingId, StreamSession existing) in sessions)
        {
            if (existing.Url == directLink)
            {
                existing.Touch();
                return existingId;
            }
        }

        string id = Guid.NewGuid().ToString("N");
        sessions[id] = new StreamSession(directLink, fileName);
        return id;
    }

    private StreamSession GetSession(string id)
    {
        if (!sessions.TryGetValue(id, out StreamSession? session)) throw new SessionNotFoundException();
        session.Touch();
        return session;
    }

    // ── Analyse ──────────────────────────────────────────────────────────────

    /// <summary>Durée, pistes audio et sous-titres (analyse mise en cache pour la session).</summary>
    public async Task<StreamInfoDto> GetInfo(string id, TrackPreferences? preferences, CancellationToken cancellationToken, TranscodeOptions? options = null)
    {
        StreamSession session = GetSession(id);
        ProbeResult probe;
        try
        {
            Task<ProbeResult> task;
            lock (session.Lock)
            {
                // Une analyse échouée n'est pas gardée : on la retentera à la prochaine demande.
                if (session.Probe == null || session.Probe.IsFaulted || session.Probe.IsCanceled)
                    session.Probe = Probe(session.Url);
                task = session.Probe;
            }
            probe = await task.WaitAsync(cancellationToken);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }

        options ??= TranscodeOptions.Default;
        (int? defaultAudio, int? defaultSubtitle) = PickDefaults(probe, preferences ?? TrackPreferences.None);
        VideoEncoder encoder = await EncoderFor(probe, options);
        (int outWidth, int outHeight) = probe.OutputSize(options.MaxWidth);
        return new StreamInfoDto(
            id,
            probe.Duration,
            probe.VideoCodec,
            probe.Width,
            probe.Height,
            probe.Hdr,
            !probe.VideoCopy,
            probe.Audio.Select(a => new StreamAudioTrackDto(a.Index, a.Codec, a.Language, a.Title, a.Channels, a.Default)).ToList(),
            probe.Subtitles.Select(s => new StreamSubtitleTrackDto(s.Index, s.Codec, s.Language, s.Title, s.Forced, s.Default, s.TextBased)).ToList(),
            defaultAudio,
            defaultSubtitle)
        {
            Bitrate = probe.Bitrate,
            Container = probe.Container,
            FrameRate = probe.FrameRate,
            PixelFormat = probe.PixelFormat,
            OutputWidth = outWidth,
            OutputHeight = outHeight,
            Encoder = EncoderName(encoder),
        };
    }

    private async Task<ProbeResult> Probe(string url)
    {
        using var cts = new CancellationTokenSource(ProbeTimeout);
        var psi = new ProcessStartInfo(ffprobePath)
        {
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            UseShellExecute = false,
        };
        foreach (string arg in new[]
                 {
                     "-v", "error", "-print_format", "json", "-show_format", "-show_streams",
                     "-protocol_whitelist", "http,https,tcp,tls,crypto", "-i", url,
                 })
            psi.ArgumentList.Add(arg);

        using Process process = StartProcess(psi);
        Task<string> stdout = process.StandardOutput.ReadToEndAsync(cts.Token);
        Task<string> stderr = process.StandardError.ReadToEndAsync(cts.Token);
        try
        {
            await process.WaitForExitAsync(cts.Token);
        }
        catch (OperationCanceledException)
        {
            Kill(process);
            throw new InvalidOperationException("L'analyse du fichier a pris trop de temps.");
        }

        string json = await stdout;
        if (process.ExitCode != 0)
        {
            string error = (await stderr).Trim();
            logger.LogWarning("ffprobe a échoué ({Code}) : {Error}", process.ExitCode, error);
            throw new InvalidOperationException("Impossible d'analyser le fichier.");
        }

        return ParseProbe(json);
    }

    public static ProbeResult ParseProbe(string json)
    {
        using JsonDocument doc = JsonDocument.Parse(json);
        JsonElement root = doc.RootElement;

        double duration = 0;
        long bitrate = 0;
        string? container = null;
        if (root.TryGetProperty("format", out JsonElement format))
        {
            duration = ParseDouble(Str(format, "duration"));
            bitrate = (long)ParseDouble(Str(format, "bit_rate"));
            container = Str(format, "format_name")?.Split(',')[0];
        }

        var audio = new List<AudioTrack>();
        var subtitles = new List<SubtitleTrack>();
        JsonElement? video = null;

        if (root.TryGetProperty("streams", out JsonElement streams))
        {
            foreach (JsonElement s in streams.EnumerateArray())
            {
                string? type = Str(s, "codec_type");
                string codec = Str(s, "codec_name") ?? "?";
                string? language = Tag(s, "language");
                if (language is "und") language = null;
                string? title = Tag(s, "title");
                bool isDefault = Disposition(s, "default");

                switch (type)
                {
                    case "video" when video == null && !Disposition(s, "attached_pic"):
                        video = s.Clone();
                        break;
                    case "audio":
                        audio.Add(new AudioTrack(audio.Count, codec, language, title,
                            s.TryGetProperty("channels", out JsonElement ch) && ch.TryGetInt32(out int c) ? c : 0, isDefault));
                        break;
                    case "subtitle":
                        subtitles.Add(new SubtitleTrack(subtitles.Count, codec, language, title,
                            Disposition(s, "forced") || (title?.Contains("forc", StringComparison.OrdinalIgnoreCase) ?? false),
                            isDefault, TextSubtitleCodecs.Contains(codec)));
                        break;
                }

                // MKV : la durée est souvent seulement dans les tags de piste (« 01:23:45.678000000 »).
                if (duration <= 0 && Tag(s, "DURATION") is string tagDuration &&
                    TimeSpan.TryParse(tagDuration.Length > 16 ? tagDuration[..16] : tagDuration, CultureInfo.InvariantCulture, out TimeSpan ts))
                    duration = ts.TotalSeconds;
            }
        }

        if (video is not JsonElement v)
            throw new InvalidOperationException("Aucune piste vidéo dans ce fichier.");

        string videoCodec = Str(v, "codec_name") ?? "?";
        string? pixFmt = Str(v, "pix_fmt");
        string? transfer = Str(v, "color_transfer");
        int width = v.TryGetProperty("width", out JsonElement w) && w.TryGetInt32(out int wi) ? wi : 0;
        int height = v.TryGetProperty("height", out JsonElement h) && h.TryGetInt32(out int hi) ? hi : 0;

        double frameRate = ParseRate(Str(v, "avg_frame_rate")) is > 0 and var avg ? avg : ParseRate(Str(v, "r_frame_rate"));

        bool hdr = transfer is "smpte2084" or "arib-std-b67";
        // Les navigateurs ne lisent que le H.264 8 bits 4:2:0 (pas le « High 10 » des animes, par ex.).
        bool videoCopy = videoCodec == "h264" && (pixFmt is "yuv420p" or "yuvj420p") && !hdr;

        return new ProbeResult(duration, videoCodec, width, height, hdr, videoCopy, audio, subtitles)
        {
            Bitrate = bitrate,
            Container = container,
            FrameRate = frameRate,
            PixelFormat = pixFmt,
        };
    }

    /// <summary>
    /// Préférences de pistes : langue de la release (VF/MULTI/VOSTFR) et, si choisies, langues audio
    /// (code ISO 639-1 ou « original ») et sous-titres (code ISO 639-1 ou « off ») imposées.
    /// </summary>
    public record TrackPreferences(string? ReleaseLanguage, string? Audio = null, string? Subtitle = null)
    {
        public static readonly TrackPreferences None = new(null);
    }

    public static (int? Audio, int? Subtitle) PickDefaults(ProbeResult probe, string? preferredLanguage) =>
        PickDefaults(probe, new TrackPreferences(preferredLanguage));

    /// <summary>
    /// Pistes par défaut. Sans langue audio/sous-titres imposée, selon la langue de la release :
    /// VF/MULTI → audio français (+ sous-titres forcés français), VOSTFR → audio original + sous-titres
    /// français complets, sinon les pistes par défaut du fichier.
    /// Langue audio imposée → première piste de cette langue (hors audiodescription), « original » → VO.
    /// Sous-titres imposés → complets si l'audio est dans une autre langue, sinon seulement les forcés.
    /// </summary>
    public static (int? Audio, int? Subtitle) PickDefaults(ProbeResult probe, TrackPreferences preferences)
    {
        string? preferredLanguage = preferences.ReleaseLanguage;
        AudioTrack? audio = null;
        if (probe.Audio.Count > 0)
        {
            AudioTrack fallback = probe.Audio.FirstOrDefault(a => a.Default) ?? probe.Audio[0];
            AudioTrack original = probe.Audio.Where(a => !IsFrench(a.Language, a.Title) && !IsAudioDescription(a.Title))
                .OrderBy(a => a.Default ? 0 : 1).FirstOrDefault() ?? fallback;
            AudioTrack auto = preferredLanguage switch
            {
                "VF" or "MULTI" => BestAudio("fr") ?? fallback,
                "VOSTFR" => original,
                _ => fallback,
            };
            audio = preferences.Audio switch
            {
                null => auto,
                "original" => original,
                string code => BestAudio(code) ?? auto,
            };

            AudioTrack? BestAudio(string code) => probe.Audio
                .Where(a => IsLanguage(code, a.Language, a.Title))
                .OrderBy(a => IsAudioDescription(a.Title) ? 1 : 0)
                .ThenBy(a => IsQuebec(a.Title) ? 1 : 0)
                .ThenBy(a => a.Default ? 0 : 1)
                .FirstOrDefault();
        }

        SubtitleTrack? subtitle;
        if (preferences.Subtitle == "off")
        {
            subtitle = null;
        }
        else if (preferences.Subtitle is string code)
        {
            List<SubtitleTrack> matching = probe.Subtitles.Where(s => s.TextBased && IsLanguage(code, s.Language, s.Title)).ToList();
            bool sameLanguage = audio != null && IsLanguage(code, audio.Language, audio.Title);
            subtitle = sameLanguage
                ? matching.FirstOrDefault(s => s.Forced)
                : matching.OrderBy(s => s.Forced ? 1 : 0).ThenBy(s => IsSdh(s.Title) ? 1 : 0).FirstOrDefault();
        }
        else
        {
            bool frenchAudio = audio != null && IsFrench(audio.Language, audio.Title);
            IEnumerable<SubtitleTrack> frenchSubs = probe.Subtitles.Where(s => s.TextBased && IsFrench(s.Language, s.Title));
            if (frenchAudio)
                subtitle = frenchSubs.FirstOrDefault(s => s.Forced);
            else if (preferredLanguage is "VOSTFR" or "VF" or "MULTI")
                subtitle = frenchSubs.Where(s => !s.Forced).OrderBy(s => IsSdh(s.Title) ? 1 : 0).FirstOrDefault();
            else
                subtitle = probe.Subtitles.FirstOrDefault(s => s.TextBased && (s.Default || s.Forced));
        }

        return (audio?.Index, subtitle?.Index);
    }

    /// <summary>Codes ISO 639-2 (bibliographique et terminologique) des langues proposées dans les réglages.</summary>
    private static readonly Dictionary<string, string[]> LanguageCodes = new()
    {
        ["fr"] = ["fre", "fra", "fr"],
        ["en"] = ["eng", "en"],
        ["es"] = ["spa", "es"],
        ["de"] = ["ger", "deu", "de"],
        ["it"] = ["ita", "it"],
        ["pt"] = ["por", "pt"],
        ["ja"] = ["jpn", "ja"],
        ["ko"] = ["kor", "ko"],
    };

    /// <summary>Vrai si la piste (étiquette de langue ou, à défaut, titre) est dans la langue <paramref name="code"/> (ISO 639-1).</summary>
    public static bool IsLanguage(string code, string? language, string? title)
    {
        if (code == "fr") return IsFrench(language, title);
        string[] codes = LanguageCodes.TryGetValue(code, out string[]? known) ? known : [code];
        if (language != null) return codes.Contains(language, StringComparer.OrdinalIgnoreCase);
        // Sans étiquette, le titre peut porter le code de langue (« ENG », « Japanese »…).
        return title != null && (codes.Any(c => Regex.IsMatch(title, $@"\b{c}\b", RegexOptions.IgnoreCase)) ||
            (LanguageNames.TryGetValue(code, out string? names) && Regex.IsMatch(title, $@"\b({names})\b", RegexOptions.IgnoreCase)));
    }

    private static readonly Dictionary<string, string> LanguageNames = new()
    {
        ["en"] = "english|anglais",
        ["es"] = "spanish|espa[nñ]ol|espagnol|castellano|latino",
        ["de"] = "german|deutsch|allemand",
        ["it"] = "italian|italiano|italien",
        ["pt"] = "portuguese|portugu[eê]s|portugais",
        ["ja"] = "japanese|japonais",
        ["ko"] = "korean|cor[ée]en",
    };

    private static bool IsFrench(string? language, string? title) =>
        language is "fre" or "fra" or "fr" ||
        (title != null && FrenchTitle().IsMatch(title));

    private static bool IsQuebec(string? title) => title != null && QuebecTitle().IsMatch(title);
    private static bool IsAudioDescription(string? title) => title != null && AudioDescriptionTitle().IsMatch(title);
    private static bool IsSdh(string? title) => title != null && SdhTitle().IsMatch(title);

    [GeneratedRegex(@"\b(fr|fre|fra|french|fran[cç]ais|vff?|vfq|vfi|truefrench)\b", RegexOptions.IgnoreCase)]
    private static partial Regex FrenchTitle();

    [GeneratedRegex(@"\b(vfq|qu[ée]b|canad)", RegexOptions.IgnoreCase)]
    private static partial Regex QuebecTitle();

    [GeneratedRegex(@"\b(ad|audio ?desc\w*|description)\b", RegexOptions.IgnoreCase)]
    private static partial Regex AudioDescriptionTitle();

    [GeneratedRegex(@"\b(sdh|cc|malentendant\w*|hearing)\b", RegexOptions.IgnoreCase)]
    private static partial Regex SdhTitle();

    // ── Lecture ──────────────────────────────────────────────────────────────

    /// <summary>
    /// Envoie le fichier en MP4 fragmenté à partir de <paramref name="start"/> secondes, avec la piste audio
    /// <paramref name="audioIndex"/>. Les sous-titres texte sont extraits en parallèle pour <paramref name="playId"/>.
    /// Une nouvelle lecture de la même session arrête la précédente (déplacement dans la vidéo, changement de piste).
    /// Si l'encodage matériel échoue au démarrage (pilote, codec non pris en charge), on relance sur le processeur.
    /// </summary>
    public async Task Play(HttpContext http, string id, double start, int audioIndex, string playId, TranscodeOptions? options = null)
    {
        options ??= TranscodeOptions.Default;
        CancellationToken aborted = http.RequestAborted;
        StreamSession session = GetSession(id);
        ProbeResult probe = await (session.Probe ?? Probe(session.Url)).WaitAsync(aborted);

        if (probe.Audio.Count > 0 && (audioIndex < 0 || audioIndex >= probe.Audio.Count))
            throw new InvalidOperationException("Piste audio inconnue.");
        start = Math.Clamp(start, 0, Math.Max(0, probe.Duration - 1));

        string dir = Path.Combine(workRoot, playId);
        VideoEncoder[] encoders = await EncoderFor(probe, options) == VideoEncoder.Vaapi
            ? [VideoEncoder.Vaapi, VideoEncoder.Cpu]
            : [probe.VideoCopy ? VideoEncoder.Copy : VideoEncoder.Cpu];
        byte[] buffer = new byte[64 * 1024];

        for (int attempt = 0; attempt < encoders.Length; attempt++)
        {
            VideoEncoder encoder = encoders[attempt];
            (ActivePlay play, Process process, ConcurrentQueue<string> stderrTail) =
                Launch(session, probe, start, audioIndex, playId, dir, encoder, options.MaxWidth);
            try
            {
                Stream output = process.StandardOutput.BaseStream;

                // On attend les premiers octets avant d'envoyer les en-têtes : un échec immédiat
                // d'ffmpeg devient une vraie erreur HTTP (ou un repli sur le processeur) au lieu d'une vidéo vide.
                int read = await output.ReadAsync(buffer, aborted);
                if (read == 0)
                {
                    await process.WaitForExitAsync(aborted);
                    string error = string.Join(" | ", stderrTail);
                    if (attempt < encoders.Length - 1)
                    {
                        logger.LogWarning("Transcodage {Encoder} impossible, repli sur le processeur : {Error}", encoder, error);
                        continue;
                    }
                    logger.LogWarning("ffmpeg n'a rien produit ({Code}) : {Error}", process.ExitCode, error);
                    http.Response.StatusCode = StatusCodes.Status502BadGateway;
                    await http.Response.WriteAsync("La conversion du fichier a échoué.", aborted);
                    return;
                }

                http.Features.Get<IHttpResponseBodyFeature>()?.DisableBuffering();
                http.Response.ContentType = "video/mp4";
                http.Response.Headers.CacheControl = "no-store";

                do
                {
                    await http.Response.Body.WriteAsync(buffer.AsMemory(0, read), aborted);
                    play.AddSent(read);
                    read = await output.ReadAsync(buffer, aborted);
                } while (read > 0);

                await process.WaitForExitAsync(aborted);
                if (process.ExitCode != 0 && !play.Stopped)
                    logger.LogWarning("ffmpeg s'est arrêté en erreur ({Code}) : {Error}", process.ExitCode, string.Join(" | ", stderrTail));
                return;
            }
            catch (OperationCanceledException) when (aborted.IsCancellationRequested)
            {
                // Le navigateur a fermé la connexion (pause longue, déplacement, fermeture du lecteur).
                return;
            }
            catch (Exception) when (aborted.IsCancellationRequested || play.Stopped)
            {
                // Lecture remplacée par une autre (processus arrêté pendant la copie).
                return;
            }
            finally
            {
                // Les fichiers de sous-titres restent lisibles jusqu'à la lecture suivante.
                play.Stop(deleteFiles: false);
            }
        }
    }

    /// <summary>Démarre ffmpeg et en fait la lecture courante de la session (la précédente est arrêtée).</summary>
    private (ActivePlay Play, Process Process, ConcurrentQueue<string> StderrTail) Launch(
        StreamSession session, ProbeResult probe, double start, int audioIndex, string playId, string dir,
        VideoEncoder encoder, int maxWidth)
    {
        Directory.CreateDirectory(dir);
        var psi = new ProcessStartInfo(ffmpegPath)
        {
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            UseShellExecute = false,
        };
        foreach (string arg in BuildArguments(session.Url, probe, start, audioIndex, dir, hasZscale.Value, encoder, maxWidth, vaapiDevice))
            psi.ArgumentList.Add(arg);

        Process process = StartProcess(psi);
        var play = new ActivePlay(playId, process, dir, start, encoder, probe.FrameRate);
        var stderrTail = new ConcurrentQueue<string>();
        process.ErrorDataReceived += (sender, e) =>
        {
            if (string.IsNullOrWhiteSpace(e.Data)) return;
            if (play.TryReadProgress(e.Data)) return;
            stderrTail.Enqueue(e.Data);
            while (stderrTail.Count > 20) stderrTail.TryDequeue(out _);
        };
        process.BeginErrorReadLine();

        ActivePlay? previous;
        lock (session.Lock)
        {
            previous = session.Current;
            session.Current = play;
        }
        // Un repli sur le processeur réutilise le dossier de la tentative précédente : on ne l'efface pas.
        previous?.Stop(deleteFiles: previous.Dir != dir);
        return (play, process, stderrTail);
    }

    /// <summary>Encodeur vidéo qui sera utilisé : copie si possible, sinon l'iGPU s'il est demandé et disponible.</summary>
    private async Task<VideoEncoder> EncoderFor(ProbeResult probe, TranscodeOptions options)
    {
        if (probe.VideoCopy) return VideoEncoder.Copy;
        if (options.PreferHardware && (await GetHardwareStatus()).VaapiAvailable) return VideoEncoder.Vaapi;
        return VideoEncoder.Cpu;
    }

    public static List<string> BuildArguments(
        string url, ProbeResult probe, double start, int audioIndex, string subtitleDir, bool tonemap,
        VideoEncoder encoder = VideoEncoder.Cpu, int maxWidth = 1920, string vaapiDevice = DefaultVaapiDevice)
    {
        if (probe.VideoCopy) encoder = VideoEncoder.Copy;
        var args = new List<string>
        {
            "-hide_banner", "-loglevel", "error", "-nostdin",
            // Progression (vitesse, images/s, position) toutes les secondes sur stderr, pour les statistiques du lecteur.
            "-progress", "pipe:2", "-stats_period", "1",
            "-reconnect", "1", "-reconnect_streamed", "1", "-reconnect_on_network_error", "1", "-reconnect_delay_max", "10",
            "-protocol_whitelist", "http,https,tcp,tls,crypto",
            "-fflags", "+genpts",
            // Horodatage d'origine conservé : les sous-titres WebVTT restent en temps absolu du fichier
            // (ffmpeg décale mal les pistes de sous-titres après un -ss), la vidéo est ramenée à 0 plus bas.
            "-copyts",
        };
        if (encoder == VideoEncoder.Vaapi)
        {
            // Décodage, conversion HDR → SDR, mise à l'échelle et encodage sur l'iGPU : les images ne repassent
            // pas par la mémoire centrale.
            args.AddRange([
                "-init_hw_device", $"vaapi=va:{vaapiDevice}", "-filter_hw_device", "va",
                "-hwaccel", "vaapi", "-hwaccel_device", "va", "-hwaccel_output_format", "vaapi",
            ]);
        }
        string startText = start.ToString("0.###", CultureInfo.InvariantCulture);
        if (start > 0) args.AddRange(["-ss", startText]);
        args.AddRange(["-i", url]);

        // ── Sortie 1 : MP4 fragmenté (vidéo + une piste audio) ──
        args.AddRange(["-map", "0:v:0"]);
        (int outWidth, int outHeight) = probe.OutputSize(maxWidth);
        bool downscale = outWidth != probe.Width;
        switch (encoder)
        {
            case VideoEncoder.Copy:
                args.AddRange(["-c:v", "copy"]);
                break;

            case VideoEncoder.Vaapi:
            {
                var filters = new List<string>();
                if (probe.Hdr) filters.Add("tonemap_vaapi=format=nv12:matrix=bt709:primaries=bt709:transfer=bt709");
                filters.Add(downscale ? $"scale_vaapi=w={outWidth}:h={outHeight}:format=nv12" : "scale_vaapi=format=nv12");
                int bitrate = outHeight >= 1500 ? 20_000 : outHeight >= 900 ? 8_000 : 5_000; // kb/s
                args.AddRange([
                    "-vf", string.Join(',', filters),
                    "-c:v", "h264_vaapi", "-profile:v", "high",
                    "-rc_mode", "VBR", "-b:v", $"{bitrate}k", "-maxrate", $"{bitrate * 3 / 2}k", "-bufsize", $"{bitrate * 2}k",
                    "-g", "48",
                ]);
                break;
            }

            default:
            {
                var filters = new List<string>();
                if (downscale) filters.Add($"scale={outWidth}:{outHeight}");
                if (probe.Hdr && tonemap)
                    filters.Add("zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv");
                filters.Add("format=yuv420p");
                args.AddRange([
                    "-vf", string.Join(',', filters),
                    "-c:v", "libx264", "-preset", "veryfast", "-crf", "21", "-profile:v", "high",
                    // Image clé toutes les ~2 s : démarrage et déplacements rapides.
                    "-g", "48", "-keyint_min", "48", "-sc_threshold", "0",
                ]);
                break;
            }
        }

        if (probe.Audio.Count > 0)
        {
            AudioTrack track = probe.Audio[audioIndex];
            args.AddRange(["-map", $"0:a:{audioIndex}"]);
            if (track.Codec == "aac") args.AddRange(["-c:a", "copy"]);
            else args.AddRange(["-c:a", "aac", "-b:a", "192k", "-ac", "2"]);
        }

        if (start > 0) args.AddRange(["-output_ts_offset", "-" + startText]);
        args.AddRange([
            "-max_muxing_queue_size", "4096",
            "-movflags", "frag_keyframe+empty_moov+default_base_moof", "-frag_duration", "2000000",
            "-f", "mp4", "pipe:1",
        ]);

        // ── Sorties suivantes : chaque piste de sous-titres texte en WebVTT, écrite au fil de la lecture ──
        foreach (SubtitleTrack sub in probe.Subtitles.Where(s => s.TextBased))
        {
            args.AddRange([
                "-map", $"0:s:{sub.Index}", "-c:s", "webvtt", "-flush_packets", "1",
                "-f", "webvtt", Path.Combine(subtitleDir, $"{sub.Index}.vtt"),
            ]);
        }

        return args;
    }

    // ── Accélération matérielle ──────────────────────────────────────────────

    /// <summary>Disponibilité de l'iGPU Intel (VAAPI) : détectée une fois, puis gardée jusqu'à <paramref name="refresh"/>.</summary>
    public Task<TranscodeHardwareDto> GetHardwareStatus(bool refresh = false)
    {
        lock (hardwareLock)
        {
            if (refresh || hardwareStatus == null || hardwareStatus.IsFaulted) hardwareStatus = DetectVaapi();
            return hardwareStatus;
        }
    }

    /// <summary>Encode une seconde de mire sur l'iGPU : seul moyen fiable de savoir si pilote et périphérique fonctionnent.</summary>
    private async Task<TranscodeHardwareDto> DetectVaapi()
    {
        if (!File.Exists(vaapiDevice))
            return new TranscodeHardwareDto(false, vaapiDevice,
                $"{vaapiDevice} introuvable : le conteneur n'a pas accès à l'iGPU (devices: /dev/dri).");

        var psi = new ProcessStartInfo(ffmpegPath)
        {
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            UseShellExecute = false,
        };
        foreach (string arg in new[]
                 {
                     "-hide_banner", "-loglevel", "error", "-nostdin",
                     "-init_hw_device", $"vaapi=va:{vaapiDevice}", "-filter_hw_device", "va",
                     "-f", "lavfi", "-i", "testsrc2=size=1280x720:rate=24", "-t", "1",
                     "-vf", "format=nv12,hwupload", "-c:v", "h264_vaapi", "-f", "null", "-",
                 })
            psi.ArgumentList.Add(arg);

        try
        {
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(20));
            using Process process = StartProcess(psi);
            Task<string> stderr = process.StandardError.ReadToEndAsync(cts.Token);
            await process.StandardOutput.ReadToEndAsync(cts.Token);
            await process.WaitForExitAsync(cts.Token);
            string error = (await stderr).Trim();
            if (process.ExitCode == 0)
            {
                logger.LogInformation("Encodage matériel VAAPI disponible ({Device}).", vaapiDevice);
                return new TranscodeHardwareDto(true, vaapiDevice, null);
            }
            string reason = error.Split('\n', StringSplitOptions.RemoveEmptyEntries).LastOrDefault() ?? $"code {process.ExitCode}";
            logger.LogWarning("Encodage matériel VAAPI indisponible : {Error}", error);
            return new TranscodeHardwareDto(false, vaapiDevice, $"Test d'encodage VAAPI échoué : {reason}");
        }
        catch (Exception ex) when (ex is InvalidOperationException or OperationCanceledException)
        {
            return new TranscodeHardwareDto(false, vaapiDevice, ex is OperationCanceledException
                ? "Test d'encodage VAAPI trop long."
                : ex.Message);
        }
    }

    /// <summary>
    /// Point de départ réel d'une lecture à <paramref name="time"/> s. Quand la vidéo est copiée, ffmpeg ne peut
    /// démarrer que sur une image clé : on renvoie celle qui précède, pour que le client sache exactement
    /// à quel instant correspond le début du flux (position affichée, synchro des sous-titres).
    /// </summary>
    public async Task<double> SeekPoint(string id, double time, CancellationToken cancellationToken)
    {
        StreamSession session = GetSession(id);
        ProbeResult probe = await (session.Probe ?? Probe(session.Url)).WaitAsync(cancellationToken);
        time = Math.Clamp(time, 0, Math.Max(0, probe.Duration - 1));
        if (!probe.VideoCopy || time <= 0) return time;

        using var cts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        cts.CancelAfter(TimeSpan.FromSeconds(15));
        var psi = new ProcessStartInfo(ffprobePath)
        {
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            UseShellExecute = false,
        };
        foreach (string arg in new[]
                 {
                     "-v", "error", "-protocol_whitelist", "http,https,tcp,tls,crypto",
                     "-read_intervals", time.ToString("0.###", CultureInfo.InvariantCulture) + "%+#1",
                     "-select_streams", "v:0", "-show_entries", "packet=pts_time,flags", "-of", "csv=p=0", "-i", session.Url,
                 })
            psi.ArgumentList.Add(arg);

        using Process process = StartProcess(psi);
        try
        {
            Task<string> stderr = process.StandardError.ReadToEndAsync(cts.Token);
            string output = await process.StandardOutput.ReadToEndAsync(cts.Token);
            await process.WaitForExitAsync(cts.Token);
            await stderr;
            // « 1234.567000,K__ »
            string[] first = output.Split('\n', StringSplitOptions.RemoveEmptyEntries).FirstOrDefault()?.Split(',') ?? [];
            if (first.Length >= 2 && first[1].StartsWith('K') &&
                double.TryParse(first[0], NumberStyles.Float, CultureInfo.InvariantCulture, out double keyframe) &&
                keyframe <= time + 0.01 && keyframe > time - 30)
                return keyframe;
        }
        catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
        {
            Kill(process);
        }
        return time;
    }

    /// <summary>État de la conversion pour la lecture <paramref name="playId"/> ; null si elle a été remplacée.</summary>
    public StreamStatsDto? GetStats(string id, string playId)
    {
        StreamSession session = GetSession(id);
        ActivePlay? play = session.Current;
        if (play == null || play.Id != playId) return null;
        return new StreamStatsDto(
            !play.Exited,
            play.VideoCopy,
            play.BytesSent,
            Math.Round((DateTime.UtcNow - play.StartedAt).TotalSeconds, 2),
            play.Speed,
            play.Fps,
            play.Reached is double r ? Math.Round(r, 2) : null,
            EncoderName(play.Encoder));
    }

    private static string EncoderName(VideoEncoder encoder) => encoder switch
    {
        VideoEncoder.Copy => "copy",
        VideoEncoder.Vaapi => "vaapi",
        _ => "cpu",
    };

    // ── Sous-titres ──────────────────────────────────────────────────────────

    /// <summary>
    /// Sous-titres extraits jusqu'ici pour la lecture <paramref name="playId"/> (cues complètes seulement ;
    /// temps relatifs au début de cette lecture). Null si la lecture n'est plus la lecture courante.
    /// </summary>
    public async Task<StreamSubtitlesDto?> GetSubtitles(string id, string playId, int track, CancellationToken cancellationToken)
    {
        StreamSession session = GetSession(id);
        ActivePlay? play = session.Current;
        if (play == null || play.Id != playId) return null;

        string path = Path.Combine(play.Dir, $"{track}.vtt");
        if (!File.Exists(path)) return new StreamSubtitlesDto("WEBVTT\n\n", play.Exited);

        string text;
        await using (var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
        using (var reader = new StreamReader(stream, Encoding.UTF8))
            text = await reader.ReadToEndAsync(cancellationToken);

        text = text.Replace("\r\n", "\n");
        bool complete = play.Exited;
        // Une cue en cours d'écriture est coupée : on s'arrête au dernier bloc terminé.
        if (!complete)
        {
            int end = text.LastIndexOf("\n\n", StringComparison.Ordinal);
            text = end >= 0 ? text[..(end + 2)] : "";
        }
        return new StreamSubtitlesDto(text, complete);
    }

    // ── Entretien ────────────────────────────────────────────────────────────

    private void Cleanup()
    {
        DateTime limit = DateTime.UtcNow - SessionIdleTimeout;
        foreach ((string id, StreamSession session) in sessions)
        {
            if (session.LastAccess >= limit) continue;
            if (session.Current is { Exited: false }) continue;
            if (sessions.TryRemove(id, out StreamSession? _)) session.Current?.Stop(deleteFiles: true);
        }
    }

    private bool DetectZscale()
    {
        try
        {
            var psi = new ProcessStartInfo(ffmpegPath)
            {
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                UseShellExecute = false,
            };
            psi.ArgumentList.Add("-hide_banner");
            psi.ArgumentList.Add("-filters");
            using Process process = Process.Start(psi)!;
            string output = process.StandardOutput.ReadToEnd();
            process.WaitForExit(5000);
            bool found = output.Contains(" zscale ", StringComparison.Ordinal);
            if (!found) logger.LogInformation("ffmpeg sans zscale : la HDR sera lue sans conversion des couleurs.");
            return found;
        }
        catch (Exception ex)
        {
            logger.LogWarning(ex, "Impossible d'interroger ffmpeg.");
            return false;
        }
    }

    public void Dispose()
    {
        cleanupTimer.Dispose();
        foreach (StreamSession session in sessions.Values) session.Current?.Stop(deleteFiles: true);
        TryDeleteDirectory(workRoot);
    }

    /// <summary>Lance ffmpeg/ffprobe ; absent du serveur → InvalidOperationException (le client lit alors le lien direct).</summary>
    private static Process StartProcess(ProcessStartInfo psi)
    {
        try
        {
            return Process.Start(psi) ?? throw new InvalidOperationException($"{psi.FileName} n'a pas pu démarrer.");
        }
        catch (System.ComponentModel.Win32Exception ex)
        {
            throw new InvalidOperationException($"{psi.FileName} n'est pas installé sur le serveur.", ex);
        }
    }

    private static void Kill(Process process)
    {
        try
        {
            if (!process.HasExited) process.Kill(entireProcessTree: true);
        }
        catch (InvalidOperationException)
        {
        }
    }

    private static void TryDeleteDirectory(string path)
    {
        try
        {
            if (Directory.Exists(path)) Directory.Delete(path, recursive: true);
        }
        catch (IOException)
        {
        }
        catch (UnauthorizedAccessException)
        {
        }
    }

    private static string? Str(JsonElement e, string name) =>
        e.TryGetProperty(name, out JsonElement v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;

    private static string? Tag(JsonElement e, string name)
    {
        if (!e.TryGetProperty("tags", out JsonElement tags)) return null;
        foreach (JsonProperty p in tags.EnumerateObject())
            if (p.Name.Equals(name, StringComparison.OrdinalIgnoreCase) && p.Value.ValueKind == JsonValueKind.String)
                return p.Value.GetString();
        return null;
    }

    private static bool Disposition(JsonElement e, string name) =>
        e.TryGetProperty("disposition", out JsonElement d) && d.TryGetProperty(name, out JsonElement v) &&
        v.TryGetInt32(out int i) && i == 1;

    /// <summary>« 24000/1001 » → 23.976 ; 0 si absent ou invalide.</summary>
    private static double ParseRate(string? value)
    {
        if (value == null) return 0;
        string[] parts = value.Split('/');
        double num = ParseDouble(parts[0]);
        double den = parts.Length > 1 ? ParseDouble(parts[1]) : 1;
        return num > 0 && den > 0 ? Math.Round(num / den, 3) : 0;
    }

    private static double ParseDouble(string? value) =>
        double.TryParse(value, NumberStyles.Float, CultureInfo.InvariantCulture, out double d) ? d : 0;

    // ── Types internes ───────────────────────────────────────────────────────

    public record AudioTrack(int Index, string Codec, string? Language, string? Title, int Channels, bool Default);

    public record SubtitleTrack(int Index, string Codec, string? Language, string? Title, bool Forced, bool Default, bool TextBased);

    public record ProbeResult(
        double Duration, string VideoCodec, int Width, int Height, bool Hdr, bool VideoCopy,
        IReadOnlyList<AudioTrack> Audio, IReadOnlyList<SubtitleTrack> Subtitles)
    {
        /// <summary>Débit moyen du fichier (bits/s), 0 si inconnu.</summary>
        public long Bitrate { get; init; }
        public string? Container { get; init; }
        public double FrameRate { get; init; }
        public string? PixelFormat { get; init; }

        /// <summary>Taille de l'image envoyée au navigateur (réduite à <paramref name="maxWidth"/> en cas de transcodage).</summary>
        public (int Width, int Height) OutputSize(int maxWidth) =>
            VideoCopy || Width <= maxWidth || Width == 0
                ? (Width, Height)
                : (maxWidth, (int)Math.Round(Height * (double)maxWidth / Width / 2) * 2);
    }

    private sealed class StreamSession(string url, string fileName)
    {
        public string Url { get; } = url;
        public string FileName { get; } = fileName;
        public object Lock { get; } = new();
        public Task<ProbeResult>? Probe { get; set; }
        public ActivePlay? Current { get; set; }
        public DateTime LastAccess { get; private set; } = DateTime.UtcNow;
        public void Touch() => LastAccess = DateTime.UtcNow;
    }

    private sealed partial class ActivePlay(string id, Process process, string dir, double start, VideoEncoder encoder, double frameRate)
    {
        public string Id { get; } = id;
        public string Dir { get; } = dir;
        public double Start { get; } = start;
        public VideoEncoder Encoder { get; } = encoder;
        public bool VideoCopy => Encoder == VideoEncoder.Copy;
        public DateTime StartedAt { get; } = DateTime.UtcNow;
        public bool Stopped { get; private set; }

        private long bytesSent;
        public long BytesSent => Interlocked.Read(ref bytesSent);
        public void AddSent(int count) => Interlocked.Add(ref bytesSent, count);

        // Progression rapportée par ffmpeg (-progress). Son « out_time »/« speed » suivent la sortie la plus
        // en retard (une piste de sous-titres clairsemée) : on se fie au nombre d'images vidéo produites.
        public double? Fps { get; private set; }
        public double? Speed { get; private set; }
        public double? Reached => frames is long f && frameRate > 0 ? Start + f / frameRate : null;

        private long? frames;
        private (DateTime At, long Frames)? lastSample;

        /// <summary>Lit une ligne « clé=valeur » de -progress ; false si c'est un vrai message d'erreur.</summary>
        public bool TryReadProgress(string line)
        {
            Match m = ProgressLine().Match(line);
            if (!m.Success) return false;
            string value = m.Groups["value"].Value;
            switch (m.Groups["key"].Value)
            {
                case "frame" when long.TryParse(value, out long frame):
                    UpdateFrames(frame);
                    break;
                case "fps" when double.TryParse(value, NumberStyles.Float, CultureInfo.InvariantCulture, out double fps):
                    Fps = fps;
                    break;
            }
            return true;
        }

        /// <summary>Vitesse = durée de vidéo produite / temps écoulé entre deux rapports, lissée.</summary>
        private void UpdateFrames(long frame)
        {
            frames = frame;
            DateTime now = DateTime.UtcNow;
            if (frameRate > 0 && lastSample is var (at, previous) && (now - at).TotalSeconds >= 0.5)
            {
                double instant = (frame - previous) / frameRate / (now - at).TotalSeconds;
                Speed = Speed is double s ? Math.Round(s * 0.6 + instant * 0.4, 2) : Math.Round(instant, 2);
                lastSample = (now, frame);
            }
            else if (lastSample == null)
            {
                lastSample = (now, frame);
            }
        }

        [GeneratedRegex(@"^(?<key>[a-z0-9_]+)=(?<value>\S*)$")]
        private static partial Regex ProgressLine();

        public bool Exited
        {
            get
            {
                try { return process.HasExited; }
                catch (InvalidOperationException) { return true; }
            }
        }

        public void Stop(bool deleteFiles)
        {
            lock (this)
            {
                if (!Stopped)
                {
                    Stopped = true;
                    Kill(process);
                    process.WaitForExit(2000);
                    process.Dispose();
                }
                if (deleteFiles) TryDeleteDirectory(Dir);
            }
        }
    }
}
