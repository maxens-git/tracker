using Microsoft.EntityFrameworkCore;
using Tracker.Data;
using Tracker.Models;

namespace Tracker.Services;

/// <summary>Média dont on suit les sorties (dérivé d'un élément de la watchlist).</summary>
public record TrackedMedia(int Id, int TmdbId, MediaType MediaType, string Title, string? PosterPath, DateTime AddedAt);

/// <summary>
/// Le suivi des sorties n'est plus un choix manuel : on suit automatiquement les
/// médias de la watchlist qui n'étaient pas encore sortis au moment de leur ajout
/// (date de sortie postérieure à la date d'ajout, ou pas encore annoncée), ainsi que
/// les séries encore diffusées (nouveaux épisodes à venir). Un film ou une série
/// terminée déjà sortis quand on les ajoute n'ont pas de « sortie » à attendre.
/// </summary>
public class ReleaseTrackingService(ApiDbContext context, TmdbReleaseService tmdb, ILogger<ReleaseTrackingService> logger)
{
    /// <summary>Délai maximal accordé à TMDB lors d'un ajout à la watchlist (le worker prend le relais).</summary>
    private static readonly TimeSpan InlineTimeout = TimeSpan.FromSeconds(3);

    public async Task<List<TrackedMedia>> GetTracked(CancellationToken cancellationToken = default)
    {
        var rows = await WatchlistItems()
            .Where(i => i.ReleaseDateCheckedAt != null)
            .Select(i => new
            {
                Item = i,
                FallbackTitle = context.UserMedia
                    .Where(m => m.TmdbId == i.TmdbId && m.MediaType == i.MediaType)
                    .Select(m => m.Title)
                    .FirstOrDefault()
            })
            .AsNoTracking()
            .ToListAsync(cancellationToken);

        return rows
            .Where(r => IsTracked(r.Item))
            .OrderByDescending(r => r.Item.AddedAt)
            .ThenByDescending(r => r.Item.Id)
            .Select(r => new TrackedMedia(
                r.Item.Id,
                r.Item.TmdbId,
                r.Item.MediaType,
                (r.Item.Title ?? r.FallbackTitle).NullIfBlank() ?? "Sans titre",
                r.Item.PosterPath,
                r.Item.AddedAt))
            .ToList();
    }

    /// <summary>
    /// Interroge TMDB pour la date de sortie de l'élément et l'y enregistre (sans sauvegarder).
    /// Renvoie <c>false</c> si la résolution n'a pas pu se faire (pas de clé TMDB, erreur
    /// réseau) : l'élément reste alors à résoudre par <see cref="WatchlistReleaseDateWorker"/>.
    /// </summary>
    public async Task<bool> ResolveReleaseDate(MediaListItem item, CancellationToken cancellationToken)
    {
        ReleaseDateLookup? lookup = await tmdb.GetReleaseDate(item.TmdbId, item.MediaType, cancellationToken);
        if (lookup == null) return false;

        // Média supprimé de TMDB : rien à attendre, on le considère comme sorti le jour
        // de son ajout pour l'exclure du suivi sans le revérifier chaque jour.
        // Série encore diffusée : sa première diffusion est passée, mais de nouveaux épisodes
        // arrivent. Date laissée inconnue pour qu'elle soit suivie (et revérifiée chaque jour).
        item.ReleaseDate = !lookup.Found ? DateOnly.FromDateTime(item.AddedAt)
            : lookup.StillAiring ? null
            : lookup.Date;
        item.ReleaseDateCheckedAt = DateTime.UtcNow;
        return true;
    }

    /// <summary>
    /// Variante « au fil de l'eau » pour l'ajout à la watchlist : courte, et sans jamais
    /// faire échouer l'ajout. Permet au calendrier et aux notifications d'inclure le
    /// média tout de suite plutôt qu'au prochain passage du worker.
    /// </summary>
    public async Task TryResolveOnAdd(MediaListItem item, CancellationToken cancellationToken)
    {
        using CancellationTokenSource timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeout.CancelAfter(InlineTimeout);
        try
        {
            await ResolveReleaseDate(item, timeout.Token);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception ex)
        {
            logger.LogInformation(ex, "Date de sortie non résolue à l'ajout de {Type} {TmdbId} ; reportée au worker.",
                item.MediaType, item.TmdbId);
        }
    }

    /// <summary>Éléments de la watchlist (liste système), toutes dates confondues.</summary>
    public IQueryable<MediaListItem> WatchlistItems() =>
        context.MediaListItems.Where(i => i.MediaList.IsSystem && i.MediaList.Name == SystemLists.Watchlist);

    /// <summary>Suivi si la date de sortie est inconnue, ou strictement postérieure au jour d'ajout.</summary>
    public static bool IsTracked(MediaListItem item) =>
        item.ReleaseDate is not { } releaseDate || releaseDate > DateOnly.FromDateTime(item.AddedAt);
}
