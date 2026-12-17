using System.Globalization;
using Microsoft.EntityFrameworkCore;
using Tracker.Data;
using Tracker.Models;

namespace Tracker.Services;

public class ReleaseNotificationWorker(
    IServiceScopeFactory scopeFactory,
    ILogger<ReleaseNotificationWorker> logger) : BackgroundService
{
    private DateOnly? lastRunDate;

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        await Task.Delay(TimeSpan.FromSeconds(30), stoppingToken);

        while (!stoppingToken.IsCancellationRequested)
        {
            await Tick(stoppingToken);
            await Task.Delay(TimeSpan.FromMinutes(5), stoppingToken);
        }
    }

    /// <summary>
    /// Un cycle complet : lit les réglages une fois, vérifie qu'on est dans la fenêtre
    /// d'envoi du jour, puis notifie les sorties à venir. Tout se fait dans un seul scope.
    /// </summary>
    private async Task Tick(CancellationToken cancellationToken)
    {
        try
        {
            using IServiceScope scope = scopeFactory.CreateScope();
            ApiDbContext context = scope.ServiceProvider.GetRequiredService<ApiDbContext>();

            AppSettings? settings = await context.Settings.FirstOrDefaultAsync(s => s.Id == 1, cancellationToken);
            DateOnly today = DateOnly.FromDateTime(DateTime.Now);
            if (!ShouldRunNow(settings, today))
                return;

            logger.LogInformation("Cycle de notifications de sorties démarré pour {Date}.", today);

            TmdbReleaseService tmdb = scope.ServiceProvider.GetRequiredService<TmdbReleaseService>();
            NtfyService ntfy = scope.ServiceProvider.GetRequiredService<NtfyService>();
            List<TrackedMedia> tracked = await scope.ServiceProvider.GetRequiredService<ReleaseTrackingService>()
                .GetTracked(cancellationToken);
            bool releasesSucceeded = await NotifyUpcoming(context, tmdb, ntfy, settings!, tracked, today, cancellationToken);
            bool seasonsSucceeded = await DetectNewSeasons(context, tmdb, ntfy, settings!, tracked, today, cancellationToken);

            // Les envois réussis sont dédupliqués en base ; les échecs doivent pouvoir
            // être retentés au prochain passage, même si leur sortie est aujourd'hui.
            if (releasesSucceeded && seasonsSucceeded)
                lastRunDate = today;
            logger.LogInformation("Cycle de notifications de sorties terminé pour {Date}.", today);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception ex)
        {
            logger.LogWarning(ex, "Cycle de notifications de sorties échoué.");
        }
    }

    private bool ShouldRunNow(AppSettings? settings, DateOnly today)
    {
        if (settings == null || !settings.NtfyEnabled
            || string.IsNullOrWhiteSpace(settings.NtfyUrl) || string.IsNullOrWhiteSpace(settings.NtfyTopic))
            return false;

        if (lastRunDate == today)
            return false;

        TimeOnly configuredTime = new(
            Math.Clamp(settings.NotificationHour, 0, 23),
            Math.Clamp(settings.NotificationMinute, 0, 59));

        return TimeOnly.FromDateTime(DateTime.Now) >= configuredTime;
    }

    private async Task<bool> NotifyUpcoming(
        ApiDbContext context,
        TmdbReleaseService tmdb,
        NtfyService ntfy,
        AppSettings settings,
        List<TrackedMedia> tracked,
        DateOnly today,
        CancellationToken cancellationToken)
    {
        int daysAhead = Math.Clamp(settings.NotifyDaysAhead, 0, 30);
        logger.LogInformation("Vérification des sorties à venir: {Count} médias suivis, fenêtre {DaysAhead} jours.",
            tracked.Count, daysAhead);

        bool succeeded = true;
        foreach (TrackedMedia media in tracked)
        {
            List<ReleaseCandidate> releases;
            try
            {
                releases = await tmdb.GetUpcomingReleases(media, today, daysAhead, cancellationToken);
            }
            catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
            {
                throw;
            }
            catch (Exception ex)
            {
                succeeded = false;
                logger.LogWarning(ex, "Vérification des sorties échouée pour {Type} {TmdbId}.", media.MediaType, media.TmdbId);
                continue;
            }
            if (releases.Count > 0)
            {
                logger.LogInformation("{Count} sortie(s) détectée(s) pour {Title} ({Type} {TmdbId}).",
                    releases.Count, media.Title, media.MediaType, media.TmdbId);
            }

            foreach (ReleaseCandidate release in releases)
            {
                bool alreadySent = await context.ReleaseNotifications.AnyAsync(n =>
                    n.TmdbId == release.TmdbId &&
                    n.MediaType == release.MediaType &&
                    n.ReleaseKey == release.ReleaseKey,
                    cancellationToken);

                if (alreadySent) continue;

                // Un envoi en échec (ntfy momentanément indisponible…) ne doit pas
                // interrompre le reste du cycle : on logue et on passe au suivant.
                ReleaseNotification notification = new(release.TmdbId, release.MediaType, release.ReleaseKey);
                try
                {
                    await ntfy.SendReleaseNotification(settings, release, cancellationToken);
                    context.ReleaseNotifications.Add(notification);
                    await context.SaveChangesAsync(cancellationToken);
                    logger.LogInformation("Notification de sortie enregistrée comme envoyée: {ReleaseTitle} ({ReleaseKey}).",
                        release.ReleaseTitle, release.ReleaseKey);
                }
                catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
                {
                    throw;
                }
                catch (Exception ex)
                {
                    succeeded = false;
                    // Un INSERT en échec ne doit pas être retenté implicitement avec
                    // chaque envoi suivant dans le même DbContext.
                    context.Entry(notification).State = EntityState.Detached;
                    logger.LogWarning(ex, "Notification de sortie échouée pour {Type} {TmdbId} ({ReleaseKey}).",
                        release.MediaType, release.TmdbId, release.ReleaseKey);
                }
            }
        }
        return succeeded;
    }

    /// <summary>
    /// Synchronise l'instantané des saisons connues (table <c>KnownSeasons</c>) avec
    /// TMDB et notifie les saisons qui viennent d'apparaître. La première rencontre
    /// d'une série (aucune saison mémorisée) ne fait que semer l'instantané sans
    /// notifier — sinon chaque saison existante déclencherait une fausse alerte.
    /// </summary>
    private async Task<bool> DetectNewSeasons(
        ApiDbContext context,
        TmdbReleaseService tmdb,
        NtfyService ntfy,
        AppSettings settings,
        List<TrackedMedia> tracked,
        DateOnly today,
        CancellationToken cancellationToken)
    {
        List<TrackedMedia> shows = tracked.Where(m => m.MediaType == MediaType.Show).ToList();
        logger.LogInformation("Vérification des nouvelles saisons: {Count} série(s) suivie(s).", shows.Count);

        bool succeeded = true;
        foreach (TrackedMedia media in shows)
        {
            List<SeasonInfo> seasons;
            try
            {
                seasons = await tmdb.GetShowSeasons(media.TmdbId, cancellationToken);
            }
            catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
            {
                throw;
            }
            catch (Exception ex)
            {
                succeeded = false;
                logger.LogWarning(ex, "Vérification des saisons échouée pour {TmdbId}.", media.TmdbId);
                continue;
            }
            if (seasons.Count == 0) continue;

            List<KnownSeason> known = await context.KnownSeasons
                .Where(s => s.TmdbId == media.TmdbId)
                .ToListAsync(cancellationToken);
            Dictionary<int, KnownSeason> knownByNumber = known.ToDictionary(k => k.SeasonNumber);

            // Aucune saison mémorisée = première rencontre : on sème sans notifier.
            bool seeding = known.Count == 0;
            if (seeding)
            {
                logger.LogInformation("Initialisation des saisons connues pour {Title} ({TmdbId}): {Count} saison(s).",
                    media.Title, media.TmdbId, seasons.Count);
            }

            foreach (SeasonInfo season in seasons)
            {
                if (knownByNumber.TryGetValue(season.SeasonNumber, out KnownSeason? existing))
                {
                    existing.SeasonName = season.Name;
                    existing.AirDate = season.AirDate;
                    existing.EpisodeCount = season.EpisodeCount;
                    existing.LastCheckedAt = DateTime.UtcNow;
                    continue;
                }

                if (!seeding && IsUpcoming(season.AirDate, today))
                {
                    try
                    {
                        logger.LogInformation("Nouvelle saison à notifier: {Title} S{Season} (air date: {AirDate}).",
                            media.Title, season.SeasonNumber, season.AirDate ?? "à confirmer");
                        await ntfy.SendSeasonAnnouncedNotification(
                            settings, media.Title, $"{media.Title} — saison {season.SeasonNumber}", season.AirDate, cancellationToken);
                        logger.LogInformation("Notification de nouvelle saison envoyée pour {Title} S{Season}.",
                            media.Title, season.SeasonNumber);
                    }
                    catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
                    {
                        throw;
                    }
                    catch (Exception ex)
                    {
                        succeeded = false;
                        logger.LogWarning(ex, "Notification de nouvelle saison échouée pour {TmdbId} S{Season}.",
                            media.TmdbId, season.SeasonNumber);
                        // Garder la saison inconnue permet de réessayer son annonce.
                        continue;
                    }
                }

                KnownSeason added = new(media.TmdbId, season.SeasonNumber, season.Name, season.AirDate, season.EpisodeCount);
                context.KnownSeasons.Add(added);
                knownByNumber.Add(season.SeasonNumber, added);
            }

            await context.SaveChangesAsync(cancellationToken);
        }
        return succeeded;
    }

    /// <summary>Une saison est « à venir » si elle n'a pas de date, ou une date non passée.</summary>
    private static bool IsUpcoming(string? airDate, DateOnly today) =>
        !DateOnly.TryParseExact(airDate, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out DateOnly date)
        || date >= today;
}
