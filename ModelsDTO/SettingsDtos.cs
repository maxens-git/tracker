using System.ComponentModel.DataAnnotations;

namespace Tracker.ModelsDTO;

public record SettingsDto(
    bool NtfyEnabled,
    string? NtfyUrl,
    string? NtfyTopic,
    string? NtfyToken,
    int NotifyDaysAhead,
    int NotificationHour,
    int NotificationMinute,
    bool TorrentsEnabled,
    string? ProwlarrUrl,
    string? ProwlarrApiKey,
    string? AllDebridApiKey,
    string? TmdbApiKey,
    string? TmdbBaseUrl,
    string? TmdbLanguage,
    DateTime UpdatedAt,
    bool? IosLocalNotificationsEnabled = null,
    string? PreferredQuality = null,
    string? PreferredLanguage = null,
    string? TranscodeHardware = null,
    string? TranscodeMaxResolution = null,
    string? PreferredAudioLanguage = null,
    string? PreferredSubtitleLanguage = null);

public record UpdateSettingsDto(
    bool NtfyEnabled,
    [StringLength(500)] string? NtfyUrl,
    [StringLength(200)] string? NtfyTopic,
    [StringLength(500)] string? NtfyToken,
    int NotifyDaysAhead,
    int NotificationHour,
    int NotificationMinute,
    // Nullable : les clients qui n'envoient pas ce champ (ex. iOS) conservent
    // la valeur existante au lieu de désactiver les torrents par défaut.
    bool? TorrentsEnabled,
    [StringLength(500)] string? ProwlarrUrl,
    [StringLength(200)] string? ProwlarrApiKey,
    [StringLength(200)] string? AllDebridApiKey,
    [StringLength(200)] string? TmdbApiKey,
    [StringLength(500)] string? TmdbBaseUrl,
    [StringLength(20)] string? TmdbLanguage,
    bool? IosLocalNotificationsEnabled = null,
    // Null = conserver la valeur actuelle (clients qui ne connaissent pas le champ) ; "" = aucune préférence.
    [RegularExpression("^(|2160p|1080p|720p)$")] string? PreferredQuality = null,
    [RegularExpression("^(|VF|MULTI|VOSTFR)$")] string? PreferredLanguage = null,
    // Lecture web (null = conserver) : « cpu » ou « vaapi », et « 1080p » ou « 2160p ».
    [RegularExpression("^(|cpu|vaapi)$")] string? TranscodeHardware = null,
    [RegularExpression("^(|1080p|2160p)$")] string? TranscodeMaxResolution = null,
    // Pistes du lecteur (null = conserver, "" = automatique) : code ISO 639-1, « original » ou « off ».
    [RegularExpression("^(|original|[a-z]{2})$")] string? PreferredAudioLanguage = null,
    [RegularExpression("^(|off|[a-z]{2})$")] string? PreferredSubtitleLanguage = null);
