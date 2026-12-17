using System.Text.RegularExpressions;
using Microsoft.EntityFrameworkCore;
using Tracker.Data;
using Tracker.Models;
using Tracker.Dtos;

namespace Tracker.Services;

/// <summary>
/// Streaming d'un torrent débridé + reprise de lecture synchronisée entre clients.
/// Dans la zone de fin (<see cref="EndWindowSeconds"/>), le film/l'épisode est loggé comme vu
/// (une seule fois par lecture : voir <see cref="PlaybackProgress.CompletedAt"/>).
/// </summary>
public partial class PlaybackService(
    ApiDbContext context,
    AllDebridService allDebrid,
    UserMediaService mediaService,
    WatchHistoryService watchHistory,
    ActivityService activity,
    ProwlarrService prowlarr,
    StreamTranscoder transcoder,
    ILogger<PlaybackService> logger)
{
    /// <summary>Aucune source lisible (en cache AllDebrid) n'a été trouvée pour la lecture automatique.</summary>
    public class NoSourceException(string message) : Exception(message);

    /// <summary>Nombre maximal de sources essayées par la lecture automatique (chaque essai = un aller-retour AllDebrid).</summary>
    private const int AutoPlayAttempts = 6;

    /// <summary>
    /// Zone de fin (générique) : 4 % de la durée, entre 1 et 5 minutes. Le média est marqué vu
    /// en y entrant, au moment même où les lecteurs proposent l'épisode suivant (même règle
    /// côté clients : PlaybackSession.endWindow, player-overlay endWindow).
    /// </summary>
    public static double EndWindowSeconds(double durationSeconds) => Math.Clamp(durationSeconds * 0.04, 60, 300);

    /// <summary>Vrai dans la zone de fin.</summary>
    public static bool IsInEndWindow(double positionSeconds, double durationSeconds) =>
        durationSeconds > 0 && durationSeconds - positionSeconds <= EndWindowSeconds(durationSeconds);

    /// <summary>En dessous de cette part, une lecture d'un média déjà terminé est une nouvelle lecture.</summary>
    private const double RestartThreshold = 0.5;

    private static readonly HashSet<string> VideoExtensions = new(StringComparer.OrdinalIgnoreCase)
    {
        ".mkv", ".mp4", ".m4v", ".avi", ".mov", ".webm", ".ts", ".m2ts", ".wmv", ".mpg", ".mpeg",
    };

    // ── Progression ──────────────────────────────────────────────────────────

    public async Task<List<PlaybackProgressDto>> GetForMedia(int tmdbId, MediaType mediaType, CancellationToken cancellationToken) =>
        (await context.PlaybackProgress.AsNoTracking()
            .Where(p => p.TmdbId == tmdbId && p.MediaType == mediaType)
            .OrderByDescending(p => p.UpdatedAt)
            .ToListAsync(cancellationToken))
        .Select(p => new PlaybackProgressDto(p))
        .ToList();

    /// <summary>Lectures en cours (non terminées), les plus récentes d'abord : pour un « Reprendre » sur l'accueil.</summary>
    public async Task<List<PlaybackProgressDto>> GetInProgress(int limit, CancellationToken cancellationToken) =>
        (await context.PlaybackProgress.AsNoTracking()
            .Where(p => p.CompletedAt == null && p.PositionSeconds > 0)
            .OrderByDescending(p => p.UpdatedAt)
            .Take(limit)
            .ToListAsync(cancellationToken))
        .Select(p => new PlaybackProgressDto(p))
        .ToList();

    public async Task<SavePlaybackProgressResultDto> Save(SavePlaybackProgressDto dto, CancellationToken cancellationToken)
    {
        MediaType mediaType = MediaTypeExtensions.Parse(dto.MediaType);
        (int season, int episode) = mediaType == MediaType.Show
            ? (dto.SeasonNumber ?? throw new InvalidOperationException("Saison manquante pour un épisode."),
               dto.EpisodeNumber ?? throw new InvalidOperationException("Épisode manquant."))
            : (0, 0);

        PlaybackProgress? progress = await context.PlaybackProgress.FirstOrDefaultAsync(p =>
            p.TmdbId == dto.TmdbId && p.MediaType == mediaType &&
            p.SeasonNumber == season && p.EpisodeNumber == episode, cancellationToken);

        if (progress == null)
        {
            progress = new PlaybackProgress(dto.TmdbId, mediaType, season, episode, dto.Magnet, dto.FileName);
            context.PlaybackProgress.Add(progress);
        }

        double ratio = dto.DurationSeconds > 0 ? dto.PositionSeconds / dto.DurationSeconds : 0;

        // Une nouvelle lecture (autre fichier, ou retour vers le début d'un média terminé)
        // réarme le marquage « vu » pour pouvoir compter un revisionnage.
        bool otherFile = progress.Magnet != dto.Magnet || progress.FileName != dto.FileName;
        if (progress.CompletedAt != null && (otherFile || ratio < RestartThreshold))
            progress.CompletedAt = null;

        progress.Magnet = dto.Magnet;
        progress.FileName = dto.FileName;
        progress.PositionSeconds = dto.PositionSeconds;
        progress.DurationSeconds = dto.DurationSeconds;
        progress.Title = dto.Title ?? progress.Title;
        progress.PosterPath = dto.PosterPath ?? progress.PosterPath;
        progress.UpdatedAt = DateTime.UtcNow;

        bool markedSeen = false;
        if (progress.CompletedAt == null && IsInEndWindow(dto.PositionSeconds, dto.DurationSeconds))
        {
            await LogWatch(dto, mediaType, season, episode, cancellationToken);
            progress.CompletedAt = DateTime.UtcNow;
            markedSeen = true;
        }

        try
        {
            await context.SaveChangesAsync(cancellationToken);
        }
        catch (DbUpdateException) when (progress.Id == 0)
        {
            // Deux clients ont créé la même ligne en même temps : l'autre a gagné, on réessaie en mise à jour.
            context.ChangeTracker.Clear();
            return await Save(dto, cancellationToken);
        }

        return new SavePlaybackProgressResultDto(new PlaybackProgressDto(progress), markedSeen);
    }

    public async Task<bool> Delete(int id, CancellationToken cancellationToken) =>
        await context.PlaybackProgress.Where(p => p.Id == id).ExecuteDeleteAsync(cancellationToken) > 0;

    /// <summary>Logge un visionnage daté de maintenant (film ou épisode), comme « Vu aujourd'hui ».</summary>
    private async Task LogWatch(SavePlaybackProgressDto dto, MediaType mediaType, int season, int episode, CancellationToken cancellationToken)
    {
        UserMedia um = await mediaService.EnsureUserMedia(dto.TmdbId, mediaType, dto.PosterPath,
            mediaType == MediaType.Movie ? dto.Runtime : null, title: dto.Title);

        if (mediaType == MediaType.Movie)
        {
            bool wasSeen = um.WatchCount > 0;
            watchHistory.AddMovieWatch(um, DateTime.UtcNow);
            activity.Log(wasSeen ? ActivityType.Rewatched : ActivityType.MarkedSeen, dto.TmdbId, mediaType, um.PosterPath);
            return;
        }

        UserEpisode? ep = await context.UserEpisodes.FirstOrDefaultAsync(e =>
            e.ShowTmdbId == dto.TmdbId && e.SeasonNumber == season && e.EpisodeNumber == episode, cancellationToken);
        if (ep == null)
        {
            ep = new UserEpisode(dto.TmdbId, season, episode, seen: false) { Runtime = dto.Runtime };
            context.UserEpisodes.Add(ep);
        }

        bool episodeWasSeen = ep.WatchCount > 0;
        watchHistory.AddEpisodeWatch(ep, DateTime.UtcNow);
        activity.Log(episodeWasSeen ? ActivityType.EpisodeRewatched : ActivityType.MarkedEpisodeSeen,
            dto.TmdbId, MediaType.Show, um.PosterPath, seasonNumber: season, episodeNumber: episode);
    }

    // ── Lecture automatique ──────────────────────────────────────────────────

    /// <summary>
    /// « Lecture » en un clic : réutilise d'abord une release déjà lue (même film, ou pack de la même
    /// saison pour un épisode), sinon cherche sur Prowlarr, classe les sources selon les préférences
    /// (qualité, langue) et lit la première qui est en cache AllDebrid.
    /// </summary>
    public async Task<AutoPlayResultDto> AutoPlay(AutoPlayRequestDto request, CancellationToken cancellationToken)
    {
        MediaType mediaType = MediaTypeExtensions.Parse(request.MediaType);
        bool episode = mediaType == MediaType.Show;
        if (episode && (request.SeasonNumber is null || request.EpisodeNumber is null))
            throw new InvalidOperationException("Saison et épisode requis pour une série.");

        // 1. Releases déjà lues : le pack de la saison contient très probablement l'épisode suivant.
        List<string> known = await context.PlaybackProgress.AsNoTracking()
            .Where(p => p.TmdbId == request.TmdbId && p.MediaType == mediaType &&
                        (!episode || p.SeasonNumber == request.SeasonNumber))
            .OrderByDescending(p => p.UpdatedAt)
            .Select(p => p.Magnet)
            .Take(10)
            .ToListAsync(cancellationToken);

        foreach (string magnet in known.Distinct().Take(2))
        {
            AutoPlayResultDto? reused = await TryPlay(magnet, MagnetName(magnet), request, cancellationToken);
            if (reused != null) return reused;
        }

        // 2. Recherche + classement selon les préférences.
        var settings = await context.Settings.AsNoTracking().FirstOrDefaultAsync(s => s.Id == 1, cancellationToken);
        List<TorrentResultDto> results = await SearchCandidates(request, episode, cancellationToken);
        List<TorrentResultDto> ranked = Rank(results, request, settings?.PreferredQuality, settings?.PreferredLanguage);

        foreach (TorrentResultDto candidate in ranked.Where(r => !known.Contains(r.MagnetUrl)).Take(AutoPlayAttempts))
        {
            AutoPlayResultDto? played = await TryPlay(candidate.MagnetUrl, candidate.Title, request, cancellationToken);
            if (played != null) return played;
        }

        throw new NoSourceException(ranked.Count == 0
            ? "Aucune source trouvée."
            : "Aucune des meilleures sources n'est en cache AllDebrid : choisissez-en une dans « Autres sources ».");
    }

    /// <summary>En dessous de ce nombre de résultats avec le titre original, on cherche aussi le titre traduit.</summary>
    private const int FewResults = 5;

    /// <summary>
    /// Recherche avec le titre original (repris par les noms de releases), puis avec le titre traduit
    /// s'il diffère et que le premier a peu donné.
    /// </summary>
    private async Task<List<TorrentResultDto>> SearchCandidates(AutoPlayRequestDto request, bool episode, CancellationToken cancellationToken)
    {
        string primary = SearchTitle(request.Title, request.OriginalTitle);
        List<TorrentResultDto> results = await SearchWithTitle(primary, request, episode, cancellationToken);
        if (results.Count < FewResults && !string.Equals(primary, request.Title, StringComparison.OrdinalIgnoreCase))
        {
            List<TorrentResultDto> translated = await SearchWithTitle(request.Title, request, episode, cancellationToken);
            results = results.Concat(translated).DistinctBy(r => r.MagnetUrl).ToList();
        }
        return results;
    }

    private async Task<List<TorrentResultDto>> SearchWithTitle(string title, AutoPlayRequestDto request, bool episode, CancellationToken cancellationToken)
    {
        if (!episode)
        {
            string query = string.Join(' ', new[] { title, request.Year }.Where(s => !string.IsNullOrWhiteSpace(s)));
            return await prowlarr.Search(query, null, null, cancellationToken);
        }

        // Épisode seul + pack de la saison : les packs sont souvent les seuls en cache.
        int season = request.SeasonNumber!.Value;
        // Séquentiel : ProwlarrService lit ses réglages via le DbContext, qui ne supporte pas les accès concurrents.
        List<TorrentResultDto> single = await prowlarr.Search($"{title} S{season:00}E{request.EpisodeNumber:00}", null, null, cancellationToken);
        List<TorrentResultDto> pack = await prowlarr.Search($"{title} S{season:00}", null, null, cancellationToken);
        return single.Concat(pack).DistinctBy(r => r.MagnetUrl).ToList();
    }

    /// <summary>
    /// Titre à chercher : l'original s'il est en alphabet latin (les releases le reprennent :
    /// « Only Murders in the Building » plutôt que le titre français), sinon le titre traduit
    /// (un titre japonais ou coréen ne correspond à aucun nom de release).
    /// </summary>
    public static string SearchTitle(string title, string? originalTitle)
    {
        if (string.IsNullOrWhiteSpace(originalTitle)) return title;
        string original = originalTitle.Trim();
        bool latin = original.All(c => c < '\u0250' || char.IsWhiteSpace(c) || char.IsPunctuation(c) || char.IsSymbol(c));
        return latin ? original : title;
    }

    /// <summary>
    /// Classe les sources pour la lecture automatique : on écarte celles qui ne contiennent pas l'épisode,
    /// puis on favorise la qualité et la langue préférées, l'épisode seul (plus léger) et les seeders.
    /// </summary>
    public static List<TorrentResultDto> Rank(IEnumerable<TorrentResultDto> results, AutoPlayRequestDto request,
        string? preferredQuality, string? preferredLanguage)
    {
        bool episode = request.EpisodeNumber != null;
        return results
            .Select(r => (result: r, info: r.Release ?? ReleaseParser.Parse(r.Title)))
            .Where(x => !episode ||
                        MatchesEpisode(x.result.Title, request.SeasonNumber, request.EpisodeNumber!.Value) ||
                        ReleaseParser.PackSeason(x.result.Title) == request.SeasonNumber)
            .OrderByDescending(x => Score(x.result, x.info, episode, preferredQuality, preferredLanguage))
            .Select(x => x.result)
            .ToList();
    }

    private static double Score(TorrentResultDto r, ReleaseInfoDto info, bool episode, string? quality, string? language)
    {
        double score = 0;

        // Qualité : la préférée d'abord ; sans préférence, le 1080p est le meilleur compromis pour du streaming.
        string target = quality ?? "1080p";
        score += info.Resolution == target ? 100
            : info.Resolution switch { "1080p" => 50, "2160p" => 40, "720p" => 30, null => 10, _ => 0 };

        // Langue : MULTI contient la VF et la VO, donc convient (un peu moins) aux deux.
        if (language != null)
        {
            if (info.Language == language) score += 80;
            else if (info.Language == "MULTI") score += language == "VF" ? 60 : 30;
        }

        if (episode && !info.SeasonPack) score += 10;
        score += Math.Log10(Math.Max(0, r.Seeders) + 1) * 10;
        return score;
    }

    /// <summary>Résout une source ; null si elle n'est pas en cache ou ne contient pas la vidéo voulue.</summary>
    private async Task<AutoPlayResultDto?> TryPlay(string magnet, string releaseTitle, AutoPlayRequestDto request, CancellationToken cancellationToken)
    {
        try
        {
            StreamResolveResultDto stream = await Resolve(
                new StreamResolveRequestDto(magnet, SeasonNumber: request.SeasonNumber, EpisodeNumber: request.EpisodeNumber),
                cancellationToken);
            return new AutoPlayResultDto(magnet, releaseTitle, ReleaseParser.Parse(releaseTitle), stream);
        }
        catch (Exception ex) when (ex is AllDebridService.NotCachedException or InvalidOperationException)
        {
            logger.LogInformation("Lecture auto : source écartée ({Reason}) : {Title}", ex.Message, releaseTitle);
            return null;
        }
    }

    /// <summary>Nom de la release porté par le magnet (paramètre dn), à défaut le magnet lui-même.</summary>
    private static string MagnetName(string magnet)
    {
        int q = magnet.IndexOf('?');
        if (q < 0) return magnet;
        foreach (string part in magnet[(q + 1)..].Split('&'))
            if (part.StartsWith("dn=", StringComparison.OrdinalIgnoreCase))
                return Uri.UnescapeDataString(part[3..].Replace('+', ' '));
        return magnet;
    }

    // ── Lien de lecture ──────────────────────────────────────────────────────

    /// <summary>
    /// Débride le magnet (s'il est en cache AllDebrid), choisit la vidéo à lire et renvoie son lien direct.
    /// </summary>
    public async Task<StreamResolveResultDto> Resolve(StreamResolveRequestDto request, CancellationToken cancellationToken)
    {
        DebridResultDto debrid = await allDebrid.Debrid(request.Magnet, cancellationToken);

        List<DebridFileDto> videos = debrid.Files
            .Where(f => VideoExtensions.Contains(Path.GetExtension(f.Filename)) && !IsSample(f.Filename))
            .OrderByDescending(f => f.Size)
            .ToList();

        if (videos.Count == 0)
            throw new InvalidOperationException("Aucun fichier vidéo dans ce torrent.");

        DebridFileDto file = PickFile(videos, request)
            ?? throw new InvalidOperationException(request.EpisodeNumber is int e
                ? $"Épisode S{request.SeasonNumber:00}E{e:00} introuvable dans ce torrent."
                : "Fichier introuvable dans ce torrent.");

        UnlockResultDto unlocked = await allDebrid.Unlock(file.Link, cancellationToken);
        string streamId = transcoder.Register(unlocked.DirectLink, file.Filename);
        return new StreamResolveResultDto(unlocked.DirectLink, file.Filename, file.Size, videos, streamId);
    }

    /// <summary>Analyse du fichier pour la lecture web, avec les pistes par défaut selon la langue préférée.</summary>
    public async Task<StreamInfoDto> StreamInfo(string streamId, CancellationToken cancellationToken)
    {
        var settings = await context.Settings.AsNoTracking()
            .Where(s => s.Id == 1)
            .Select(s => new { s.PreferredLanguage, s.PreferredAudioLanguage, s.PreferredSubtitleLanguage, s.TranscodeHardware, s.TranscodeMaxResolution })
            .FirstOrDefaultAsync(cancellationToken);
        var preferences = new StreamTranscoder.TrackPreferences(
            settings?.PreferredLanguage, settings?.PreferredAudioLanguage, settings?.PreferredSubtitleLanguage);
        return await transcoder.GetInfo(streamId, preferences, cancellationToken,
            StreamTranscoder.TranscodeOptions.From(settings?.TranscodeHardware, settings?.TranscodeMaxResolution));
    }

    /// <summary>Encodeur et définition maximale choisis dans les réglages, pour le transcodage web.</summary>
    public async Task<StreamTranscoder.TranscodeOptions> TranscodeOptions(CancellationToken cancellationToken)
    {
        var settings = await context.Settings.AsNoTracking()
            .Where(s => s.Id == 1)
            .Select(s => new { s.TranscodeHardware, s.TranscodeMaxResolution })
            .FirstOrDefaultAsync(cancellationToken);
        return StreamTranscoder.TranscodeOptions.From(settings?.TranscodeHardware, settings?.TranscodeMaxResolution);
    }

    /// <summary>Fichier demandé par nom (reprise), sinon l'épisode demandé, sinon la plus grosse vidéo.</summary>
    public static DebridFileDto? PickFile(IReadOnlyList<DebridFileDto> videos, StreamResolveRequestDto request)
    {
        if (!string.IsNullOrWhiteSpace(request.FileName))
        {
            DebridFileDto? byName = videos.FirstOrDefault(f => f.Filename == request.FileName);
            if (byName != null) return byName;
        }

        if (request.EpisodeNumber is int episode)
        {
            int? season = request.SeasonNumber;
            // Un pack de saison contient plusieurs épisodes : on ne retombe pas sur « le plus gros ».
            return videos.FirstOrDefault(f => MatchesEpisode(f.Filename, season, episode));
        }

        return videos[0];
    }

    public static bool MatchesEpisode(string filename, int? season, int episode)
    {
        string name = Path.GetFileName(filename);
        foreach (Match m in EpisodePattern().Matches(name))
        {
            int s = int.Parse(m.Groups["s"].Value);
            int e = int.Parse(m.Groups["e"].Value);
            // « S01E01-E02 » / « S01E01E02 » : épisodes doubles.
            int eEnd = m.Groups["e2"].Success ? int.Parse(m.Groups["e2"].Value) : e;
            if ((season == null || s == season) && episode >= e && episode <= eEnd)
                return true;
        }
        return false;
    }

    private static bool IsSample(string filename) =>
        SamplePattern().IsMatch(Path.GetFileNameWithoutExtension(filename));

    [GeneratedRegex(@"(?:^|[^a-z0-9])s(?<s>\d{1,2})[ ._-]?e(?<e>\d{1,3})(?:-?e(?<e2>\d{1,3}))?|(?:^|[^a-z0-9])(?<s>\d{1,2})x(?<e>\d{2,3})(?![0-9])", RegexOptions.IgnoreCase)]
    private static partial Regex EpisodePattern();

    [GeneratedRegex(@"(?:^|[^a-z])sample(?:[^a-z]|$)", RegexOptions.IgnoreCase)]
    private static partial Regex SamplePattern();
}
