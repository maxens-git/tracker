using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Caching.Memory;
using Tracker.Data;
using Tracker.Models;

namespace Tracker.Services;

/// <summary>
/// Génère un flux iCalendar (.ics) des prochaines sorties des médias suivis
/// (watchlist, voir <see cref="ReleaseTrackingService"/>),
/// destiné à un abonnement calendrier (webcal). Le contenu reflète l'état actuel
/// de la base : un média retiré disparaît du flux — donc du calendrier abonné au
/// prochain rafraîchissement. Le résultat est mis en cache pour éviter de
/// solliciter TMDB à chaque requête d'abonnement (iOS rafraîchit périodiquement).
/// </summary>
public class IcsCalendarService(
    ReleaseTrackingService tracking,
    TmdbReleaseService releases,
    IMemoryCache cache,
    IConfiguration configuration)
{
    private readonly int daysAhead = Math.Clamp(configuration.GetValue("Calendar:DaysAhead", 365), 1, 1000);
    private readonly int cacheMinutes = Math.Clamp(configuration.GetValue("Calendar:CacheMinutes", 180), 0, 1440);

    public async Task<string> BuildIcsAsync(CancellationToken cancellationToken)
    {
        List<TrackedMedia> tracked = (await tracking.GetTracked(cancellationToken)).OrderBy(m => m.Id).ToList();
        DateOnly today = DateOnly.FromDateTime(DateTime.Now);

        if (cacheMinutes == 0)
            return await GenerateAsync(tracked, today, cancellationToken);

        // Le cache doit refléter immédiatement les ajouts/retraits de suivi, y
        // compris après une restauration de sauvegarde, et changer à minuit.
        string fingerprint = Convert.ToHexString(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(
            tracked.Select(m => new { m.TmdbId, m.MediaType, m.Title, m.PosterPath }))));
        string cacheKey = $"calendar:sorties:ics:{today:yyyy-MM-dd}:{daysAhead}:{fingerprint}";
        return await cache.GetOrCreateAsync(cacheKey, async entry =>
        {
            entry.AbsoluteExpirationRelativeToNow = TimeSpan.FromMinutes(cacheMinutes);
            return await GenerateAsync(tracked, today, cancellationToken);
        }) ?? string.Empty;
    }

    private async Task<string> GenerateAsync(List<TrackedMedia> tracked, DateOnly today, CancellationToken cancellationToken)
    {
        List<ReleaseCandidate> candidates = [];
        foreach (TrackedMedia media in tracked)
            candidates.AddRange(await releases.GetUpcomingReleases(media, today, daysAhead, cancellationToken));

        // Dédoublonnage global par clé (un même épisode peut remonter pour plusieurs médias).
        IEnumerable<ReleaseCandidate> events = candidates
            .GroupBy(c => c.ReleaseKey)
            .Select(g => g.First())
            .OrderBy(c => c.ReleaseDate);

        return Render(events);
    }

    private static string Render(IEnumerable<ReleaseCandidate> events)
    {
        StringBuilder sb = new();
        AppendLine(sb, "BEGIN:VCALENDAR");
        AppendLine(sb, "VERSION:2.0");
        AppendLine(sb, "PRODID:-//Tracker//Sorties//FR");
        AppendLine(sb, "CALSCALE:GREGORIAN");
        AppendLine(sb, "METHOD:PUBLISH");
        AppendLine(sb, "X-WR-CALNAME:Tracker — Sorties");
        AppendLine(sb, "X-WR-TIMEZONE:Europe/Paris");
        AppendLine(sb, "X-PUBLISHED-TTL:PT12H");
        AppendLine(sb, "REFRESH-INTERVAL;VALUE=DURATION:PT12H");

        string stamp = DateTime.UtcNow.ToString("yyyyMMdd'T'HHmmss'Z'", CultureInfo.InvariantCulture);
        foreach (ReleaseCandidate ev in events)
        {
            // Événement « journée entière » : DTEND est exclusif, donc jour suivant.
            string start = ev.ReleaseDate.ToString("yyyyMMdd", CultureInfo.InvariantCulture);
            string end = ev.ReleaseDate.AddDays(1).ToString("yyyyMMdd", CultureInfo.InvariantCulture);

            AppendLine(sb, "BEGIN:VEVENT");
            // UID stable dérivé de la clé de sortie : un même événement garde le même
            // identifiant entre deux rafraîchissements (pas de doublon dans le calendrier).
            AppendLine(sb, $"UID:{Escape(ev.ReleaseKey)}@tracker.maxens.org");
            AppendLine(sb, $"DTSTAMP:{stamp}");
            AppendLine(sb, $"DTSTART;VALUE=DATE:{start}");
            AppendLine(sb, $"DTEND;VALUE=DATE:{end}");
            AppendLine(sb, $"SUMMARY:{Escape(ev.ReleaseTitle)}");
            AppendLine(sb, $"CATEGORIES:{(ev.MediaType == MediaType.Movie ? "Film" : "Série")}");
            AppendLine(sb, "TRANSP:TRANSPARENT");
            AppendLine(sb, "END:VEVENT");
        }

        AppendLine(sb, "END:VCALENDAR");
        return sb.ToString();
    }

    // RFC 5545 : CRLF et repli à 75 octets, sans couper un caractère UTF-8.
    private static void AppendLine(StringBuilder sb, string line)
    {
        int octets = 0;
        foreach (Rune rune in line.EnumerateRunes())
        {
            if (octets + rune.Utf8SequenceLength > 75)
            {
                sb.Append("\r\n ");
                octets = 1;
            }
            sb.Append(rune.ToString());
            octets += rune.Utf8SequenceLength;
        }
        sb.Append("\r\n");
    }

    // RFC 5545 : échappement des caractères spéciaux dans les valeurs texte.
    private static string Escape(string value) => value
        .Replace("\\", "\\\\")
        .Replace(";", "\\;")
        .Replace(",", "\\,")
        .Replace("\r\n", "\n")
        .Replace("\r", "\n")
        .Replace("\n", "\\n");
}
