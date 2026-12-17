using System.ComponentModel.DataAnnotations;
using Tracker.Models;

namespace Tracker.ModelsDTO;

/// <summary>Position de lecture enregistrée. Season/Episode sont null pour un film.</summary>
public record PlaybackProgressDto(
    int Id,
    int TmdbId,
    string MediaType,
    int? SeasonNumber,
    int? EpisodeNumber,
    double PositionSeconds,
    double DurationSeconds,
    string Magnet,
    string FileName,
    string? Title,
    string? PosterPath,
    bool Completed,
    DateTime UpdatedAt)
{
    public PlaybackProgressDto(PlaybackProgress p) : this(
        p.Id,
        p.TmdbId,
        p.MediaType.ToApiString(),
        p.MediaType == Models.MediaType.Show ? p.SeasonNumber : null,
        p.MediaType == Models.MediaType.Show ? p.EpisodeNumber : null,
        p.PositionSeconds,
        p.DurationSeconds,
        p.Magnet,
        p.FileName,
        p.Title,
        p.PosterPath,
        p.CompletedAt != null,
        p.UpdatedAt)
    { }
}

/// <summary>
/// Envoyé périodiquement par le lecteur (toutes les ~10 s, à la pause et à la fermeture).
/// Pour une série, Season/Episode sont obligatoires.
/// </summary>
public record SavePlaybackProgressDto(
    [Range(1, int.MaxValue)] int TmdbId,
    [Required, RegularExpression("(?i)^(movie|show|tv)$")] string MediaType,
    [Range(0, int.MaxValue)] int? SeasonNumber,
    [Range(1, int.MaxValue)] int? EpisodeNumber,
    [Range(0, 1_000_000)] double PositionSeconds,
    [Range(0, 1_000_000)] double DurationSeconds,
    [Required, MaxLength(10_000)] string Magnet,
    [Required, MaxLength(1000)] string FileName,
    [MaxLength(500)] string? Title = null,
    [MaxLength(500)] string? PosterPath = null,
    [Range(0, 10_000)] int? Runtime = null);

/// <summary>Réponse de l'enregistrement : <paramref name="MarkedSeen"/> indique qu'un visionnage vient d'être loggé.</summary>
public record SavePlaybackProgressResultDto(PlaybackProgressDto Progress, bool MarkedSeen);

/// <summary>
/// Demande de lien de lecture pour un magnet. Le fichier est choisi côté serveur :
/// <paramref name="FileName"/> s'il est fourni (reprise), sinon l'épisode demandé, sinon la plus grosse vidéo.
/// </summary>
public record StreamResolveRequestDto(
    [Required, MaxLength(10_000)] string Magnet,
    [MaxLength(1000)] string? FileName = null,
    [Range(0, int.MaxValue)] int? SeasonNumber = null,
    [Range(1, int.MaxValue)] int? EpisodeNumber = null);

/// <summary>
/// Lien direct prêt à lire + la liste des vidéos du torrent (pour en choisir une autre).
/// <paramref name="StreamId"/> identifie le fichier pour la lecture web via le serveur (ffmpeg).
/// </summary>
public record StreamResolveResultDto(
    string DirectLink,
    string FileName,
    long Size,
    IReadOnlyList<DebridFileDto> VideoFiles,
    string? StreamId = null);

/// <summary>Analyse d'un fichier pour la lecture web : durée, pistes, et pistes choisies par défaut.</summary>
public record StreamInfoDto(
    string StreamId,
    double Duration,
    string VideoCodec,
    int Width,
    int Height,
    bool Hdr,
    bool VideoTranscoded,
    IReadOnlyList<StreamAudioTrackDto> AudioTracks,
    IReadOnlyList<StreamSubtitleTrackDto> SubtitleTracks,
    int? DefaultAudio,
    int? DefaultSubtitle)
{
    /// <summary>Débit moyen du fichier source (bits/s), 0 si inconnu.</summary>
    public long Bitrate { get; init; }
    /// <summary>Conteneur source (« matroska », « mov »…).</summary>
    public string? Container { get; init; }
    public double FrameRate { get; init; }
    /// <summary>Format de pixels source (« yuv420p10le » = 10 bits).</summary>
    public string? PixelFormat { get; init; }
    /// <summary>Taille de l'image envoyée au navigateur.</summary>
    public int OutputWidth { get; init; }
    public int OutputHeight { get; init; }
    /// <summary>Traitement de la vidéo : « copy » (telle quelle), « cpu » (libx264) ou « vaapi » (iGPU Intel).</summary>
    public string Encoder { get; init; } = "copy";
}

/// <summary>Piste audio ; <paramref name="Index"/> est son rang parmi les pistes audio du fichier.</summary>
public record StreamAudioTrackDto(int Index, string Codec, string? Language, string? Title, int Channels, bool Default);

/// <summary>
/// Piste de sous-titres ; seules les pistes texte (<paramref name="TextBased"/>) sont lisibles sur le web,
/// les sous-titres image (PGS, VobSub) ne peuvent pas être convertis en WebVTT.
/// </summary>
public record StreamSubtitleTrackDto(int Index, string Codec, string? Language, string? Title, bool Forced, bool Default, bool TextBased);

/// <summary>Sous-titres WebVTT extraits jusqu'ici ; <paramref name="Complete"/> = extraction terminée.</summary>
public record StreamSubtitlesDto(string Vtt, bool Complete);

/// <summary>
/// Lecture en un clic d'un film, ou d'un épisode (Season/Episode requis pour une série).
/// <paramref name="OriginalTitle"/> (titre en VO) sert de préférence pour la recherche : les releases le reprennent.
/// </summary>
public record AutoPlayRequestDto(
    [Range(1, int.MaxValue)] int TmdbId,
    [Required, RegularExpression("(?i)^(movie|show|tv)$")] string MediaType,
    [Required, MaxLength(500)] string Title,
    [MaxLength(10)] string? Year = null,
    [Range(0, int.MaxValue)] int? SeasonNumber = null,
    [Range(1, int.MaxValue)] int? EpisodeNumber = null,
    [MaxLength(500)] string? OriginalTitle = null);

/// <summary>Source retenue par la lecture automatique, et son lien de lecture.</summary>
public record AutoPlayResultDto(
    string Magnet,
    string ReleaseTitle,
    ReleaseInfoDto Release,
    StreamResolveResultDto Stream);

/// <summary>Début réel d'une lecture (en secondes dans le fichier).</summary>
public record StreamSeekDto(double Start);

/// <summary>
/// État en direct d'une lecture web : octets envoyés, et progression d'ffmpeg — vitesse par rapport au temps réel
/// (sous 1, la conversion ne suit pas… sauf si le navigateur a déjà assez d'avance et ne lit plus), images/s,
/// et position atteinte dans le fichier. Les champs ffmpeg sont null tant qu'il n'a rien rapporté.
/// </summary>
public record StreamStatsDto(
    bool Running,
    bool VideoCopy,
    long BytesSent,
    double ElapsedSeconds,
    double? Speed,
    double? Fps,
    double? ReachedSeconds,
    string Encoder = "cpu");

/// <summary>
/// Disponibilité de l'encodage matériel Intel (VAAPI) sur le serveur ; <paramref name="Reason"/> explique une indisponibilité.
/// </summary>
public record TranscodeHardwareDto(bool VaapiAvailable, string Device, string? Reason);
