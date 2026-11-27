using Microsoft.AspNetCore.Mvc;
using Tracker.Models;
using Tracker.ModelsDTO;
using Tracker.Services;

namespace Tracker.Controllers;

/// <summary>
/// Médias dont les sorties sont suivies : lecture seule, dérivée de la watchlist
/// (voir <see cref="ReleaseTrackingService"/>). Pour suivre ou ne plus suivre un
/// média, on l'ajoute à la watchlist ou on l'en retire.
/// </summary>
[ApiController]
[Route("api/[controller]")]
public class TrackedMediaController(ReleaseTrackingService tracking) : ControllerBase
{
    [HttpGet]
    public async Task<ActionResult<List<TrackedMediaDto>>> GetAll(CancellationToken cancellationToken)
    {
        List<TrackedMedia> items = await tracking.GetTracked(cancellationToken);
        return items
            .Select(m => new TrackedMediaDto(m.Id, m.TmdbId, m.MediaType.ToApiString(), m.Title, m.PosterPath, m.AddedAt))
            .ToList();
    }
}
