using System.ComponentModel.DataAnnotations;
using System.ComponentModel.DataAnnotations.Schema;

namespace Tracker.Models;

[Table("Settings")]
public class AppSettings
{
    [Key]
    public int Id { get; set; } = 1;

    public bool NtfyEnabled { get; set; } = false;

    // Dernier choix enregistré depuis iOS. Null tant qu'aucun appareil ne l'a partagé.
    public bool? IosLocalNotificationsEnabled { get; set; }

    [MaxLength(500)]
    public string? NtfyUrl { get; set; }

    [MaxLength(200)]
    public string? NtfyTopic { get; set; }

    [MaxLength(500)]
    public string? NtfyToken { get; set; }

    public int NotifyDaysAhead { get; set; } = 1;

    public int NotificationHour { get; set; } = 9;

    public int NotificationMinute { get; set; } = 0;

    // Recherche de torrents (Prowlarr) + débridage (AllDebrid).
    public bool TorrentsEnabled { get; set; } = true;

    [MaxLength(500)]
    public string? ProwlarrUrl { get; set; }

    [MaxLength(200)]
    public string? ProwlarrApiKey { get; set; }

    [MaxLength(200)]
    public string? AllDebridApiKey { get; set; }

    // Préférences de la lecture en un clic (choix automatique de la source).
    // Null = pas de préférence. Qualité : « 2160p » / « 1080p » / « 720p ». Langue : « VF » / « MULTI » / « VOSTFR ».
    [MaxLength(10)]
    public string? PreferredQuality { get; set; }

    [MaxLength(10)]
    public string? PreferredLanguage { get; set; }

    // Pistes choisies à l'ouverture du lecteur (web et iOS). Null = automatique (selon PreferredLanguage).
    // Audio : code ISO 639-1 (« fr », « en »…) ou « original ». Sous-titres : code ISO 639-1 ou « off ».
    [MaxLength(10)]
    public string? PreferredAudioLanguage { get; set; }

    [MaxLength(10)]
    public string? PreferredSubtitleLanguage { get; set; }

    // Lecture web : encodeur utilisé quand la vidéo doit être transcodée.
    // Null = processeur (libx264) ; « vaapi » = iGPU Intel Quick Sync via VAAPI (repli sur le processeur s'il est absent).
    [MaxLength(10)]
    public string? TranscodeHardware { get; set; }

    // Lecture web : définition maximale d'une vidéo transcodée. Null = 1080p ; « 2160p » = 4K conservée.
    [MaxLength(10)]
    public string? TranscodeMaxResolution { get; set; }

    // Configuration TMDB (appelée directement par les clients, et par le backend
    // pour les sorties). Vide ⇒ repli sur les valeurs d'appsettings.json.
    [MaxLength(200)]
    public string? TmdbApiKey { get; set; }

    [MaxLength(500)]
    public string? TmdbBaseUrl { get; set; }

    [MaxLength(20)]
    public string? TmdbLanguage { get; set; }

    public DateTime UpdatedAt { get; set; } = DateTime.UtcNow;
}
