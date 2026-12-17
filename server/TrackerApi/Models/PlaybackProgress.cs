using System.ComponentModel.DataAnnotations;
using System.ComponentModel.DataAnnotations.Schema;

namespace Tracker.Models;

/// <summary>
/// Position de lecture d'un film ou d'un épisode streamé via AllDebrid, partagée entre le web et iOS.
/// Une ligne par film / par épisode : Season/Episode valent 0 pour un film (colonnes non nulles pour
/// que l'index unique fonctionne sous MySQL, qui tolère plusieurs NULL dans un index unique).
/// Le magnet et le nom du fichier sont gardés car le timecode n'a de sens que pour cette release-là.
/// </summary>
[Table("PlaybackProgress")]
public class PlaybackProgress
{
    public PlaybackProgress(int tmdbId, MediaType mediaType, int seasonNumber, int episodeNumber, string magnet, string fileName)
    {
        TmdbId = tmdbId;
        MediaType = mediaType;
        SeasonNumber = seasonNumber;
        EpisodeNumber = episodeNumber;
        Magnet = magnet;
        FileName = fileName;
    }

    [Key]
    public int Id { get; set; }

    public int TmdbId { get; set; }

    public MediaType MediaType { get; set; }

    /// <summary>0 pour un film.</summary>
    public int SeasonNumber { get; set; }

    /// <summary>0 pour un film.</summary>
    public int EpisodeNumber { get; set; }

    public double PositionSeconds { get; set; }

    public double DurationSeconds { get; set; }

    /// <summary>Magnet de la release lue : trop long pour être indexé, stocké en TEXT.</summary>
    public string Magnet { get; set; }

    /// <summary>Nom du fichier vidéo lu dans le torrent (pour retrouver le même fichier à la reprise).</summary>
    [MaxLength(1000)]
    public string FileName { get; set; }

    [MaxLength(500)]
    public string? Title { get; set; }

    [MaxLength(500)]
    public string? PosterPath { get; set; }

    /// <summary>
    /// Renseigné quand la lecture a franchi le seuil « vu » (90 %) et que le visionnage a été loggé.
    /// Remis à null quand une nouvelle lecture repart du début, pour pouvoir compter un revisionnage.
    /// </summary>
    public DateTime? CompletedAt { get; set; }

    public DateTime UpdatedAt { get; set; } = DateTime.UtcNow;
}
