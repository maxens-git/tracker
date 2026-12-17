using Microsoft.EntityFrameworkCore;
using Tracker.Data;
using Tracker.Models;

namespace Tracker.Services;

/// <summary>
/// Résout en tâche de fond la date de sortie TMDB des éléments de la watchlist, dont
/// dépend le suivi automatique des sorties (<see cref="ReleaseTrackingService"/>).
/// Les éléments jamais résolus sont traités au plus vite ; ceux dont la date n'est pas
/// encore annoncée, et toutes les séries, sont revérifiés une fois par jour.
/// </summary>
public class WatchlistReleaseDateWorker(
    IServiceScopeFactory scopeFactory,
    ILogger<WatchlistReleaseDateWorker> logger) : BackgroundService
{
    private const int BatchSize = 100;
    private static readonly TimeSpan Interval = TimeSpan.FromMinutes(2);
    private static readonly TimeSpan UnknownDateRecheck = TimeSpan.FromDays(1);

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        await Task.Delay(TimeSpan.FromSeconds(15), stoppingToken);

        while (!stoppingToken.IsCancellationRequested)
        {
            try
            {
                await ResolvePending(stoppingToken);
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
            {
                throw;
            }
            catch (Exception ex)
            {
                logger.LogWarning(ex, "Résolution des dates de sortie de la watchlist échouée.");
            }
            await Task.Delay(Interval, stoppingToken);
        }
    }

    /// <summary>Résout un lot d'éléments en attente. Renvoie le nombre d'éléments mis à jour.</summary>
    public async Task<int> ResolvePending(CancellationToken cancellationToken)
    {
        using IServiceScope scope = scopeFactory.CreateScope();
        ApiDbContext context = scope.ServiceProvider.GetRequiredService<ApiDbContext>();
        ReleaseTrackingService tracking = scope.ServiceProvider.GetRequiredService<ReleaseTrackingService>();

        DateTime recheckBefore = DateTime.UtcNow - UnknownDateRecheck;
        List<MediaListItem> pending = await tracking.WatchlistItems()
            .Where(i => i.ReleaseDateCheckedAt == null
                || (i.ReleaseDate == null && i.ReleaseDateCheckedAt < recheckBefore)
                // Séries : revérifiées chaque jour, une série terminée pouvant être renouvelée
                // (et pour rattraper celles résolues avant la prise en compte des séries en cours).
                || (i.MediaType == MediaType.Show && i.ReleaseDateCheckedAt < recheckBefore))
            .OrderBy(i => i.ReleaseDateCheckedAt != null)
            .ThenByDescending(i => i.AddedAt)
            .Take(BatchSize)
            .ToListAsync(cancellationToken);
        if (pending.Count == 0) return 0;

        int resolved = 0;
        foreach (MediaListItem item in pending)
        {
            try
            {
                // Pas de clé TMDB configurée : inutile d'insister sur le reste du lot.
                if (!await tracking.ResolveReleaseDate(item, cancellationToken)) break;
            }
            catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
            {
                throw;
            }
            catch (Exception ex)
            {
                // Réessayé au prochain passage (élément laissé tel quel).
                logger.LogWarning(ex, "Date de sortie introuvable pour {Type} {TmdbId}.", item.MediaType, item.TmdbId);
                continue;
            }

            resolved++;

            await Task.Delay(50, cancellationToken);
        }

        await context.SaveChangesAsync(cancellationToken);
        if (resolved > 0)
            logger.LogInformation("Dates de sortie résolues pour {Count} élément(s) de la watchlist.", resolved);
        return resolved;
    }
}
