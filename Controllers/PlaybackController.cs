using System.ComponentModel.DataAnnotations;
using Microsoft.AspNetCore.Mvc;
using Tracker.Models;
using Tracker.ModelsDTO;
using Tracker.Services;

namespace Tracker.Controllers;

[ApiController]
[Route("api/playback")]
public class PlaybackController(PlaybackService playback, StreamTranscoder transcoder, ILogger<PlaybackController> logger) : ControllerBase
{
    /// <summary>Positions de lecture d'un film, ou de tous les épisodes d'une série.</summary>
    [HttpGet]
    public Task<List<PlaybackProgressDto>> GetForMedia(
        [FromQuery, Range(1, int.MaxValue)] int tmdbId,
        [FromQuery, RegularExpression("(?i)^(movie|show|tv)$")] string type,
        CancellationToken cancellationToken) =>
        playback.GetForMedia(tmdbId, MediaTypeExtensions.Parse(type), cancellationToken);

    /// <summary>Lectures commencées mais pas terminées, les plus récentes d'abord.</summary>
    [HttpGet("in-progress")]
    public Task<List<PlaybackProgressDto>> GetInProgress([FromQuery, Range(1, 100)] int limit = 20, CancellationToken cancellationToken = default) =>
        playback.GetInProgress(limit, cancellationToken);

    /// <summary>Enregistre la position courante ; logge un visionnage au passage des 90 %.</summary>
    [HttpPut]
    public async Task<ActionResult<SavePlaybackProgressResultDto>> Save(SavePlaybackProgressDto dto, CancellationToken cancellationToken)
    {
        try
        {
            return await playback.Save(dto, cancellationToken);
        }
        catch (InvalidOperationException ex)
        {
            return BadRequest(ex.Message);
        }
    }

    [HttpDelete("{id:int}")]
    public async Task<IActionResult> Delete(int id, CancellationToken cancellationToken) =>
        await playback.Delete(id, cancellationToken) ? NoContent() : NotFound();

    /// <summary>
    /// Lecture en un clic : choisit la meilleure source en cache et renvoie son lien de lecture.
    /// Aucune source en cache → 404, Prowlarr/AllDebrid non configurés → 400, injoignables → 502.
    /// </summary>
    [HttpPost("auto")]
    public async Task<ActionResult<AutoPlayResultDto>> AutoPlay(AutoPlayRequestDto request, CancellationToken cancellationToken)
    {
        try
        {
            return await playback.AutoPlay(request, cancellationToken);
        }
        catch (PlaybackService.NoSourceException ex)
        {
            return NotFound(ex.Message);
        }
        catch (InvalidOperationException ex)
        {
            return BadRequest(ex.Message);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception ex)
        {
            logger.LogWarning(ex, "Lecture automatique échouée.");
            return StatusCode(StatusCodes.Status502BadGateway, "Prowlarr ou AllDebrid est injoignable.");
        }
    }

    /// <summary>
    /// Débride un magnet et renvoie le lien direct de la vidéo à lire.
    /// Non configuré / pas de vidéo → 400, torrent non caché → 409, AllDebrid injoignable → 502.
    /// </summary>
    [HttpPost("resolve")]
    public async Task<ActionResult<StreamResolveResultDto>> Resolve(StreamResolveRequestDto request, CancellationToken cancellationToken)
    {
        try
        {
            return await playback.Resolve(request, cancellationToken);
        }
        catch (AllDebridService.NotCachedException ex)
        {
            return Conflict(ex.Message);
        }
        catch (InvalidOperationException ex)
        {
            return BadRequest(ex.Message);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception ex)
        {
            logger.LogWarning(ex, "Résolution du lien de lecture échouée.");
            return StatusCode(StatusCodes.Status502BadGateway, "AllDebrid est injoignable.");
        }
    }

    // ── Lecture web via ffmpeg ───────────────────────────────────────────────

    /// <summary>Encodage matériel Intel (VAAPI) disponible ? <paramref name="refresh"/> relance le test.</summary>
    [HttpGet("transcoding")]
    public Task<TranscodeHardwareDto> Transcoding([FromQuery] bool refresh = false) =>
        transcoder.GetHardwareStatus(refresh);

    /// <summary>Analyse du fichier (durée, pistes audio et sous-titres). Session expirée → 404, analyse impossible → 502.</summary>
    [HttpGet("stream/{id:regex(^[[0-9a-f]]{{32}}$)}/info")]
    public async Task<ActionResult<StreamInfoDto>> StreamInfo(string id, CancellationToken cancellationToken)
    {
        try
        {
            return await playback.StreamInfo(id, cancellationToken);
        }
        catch (StreamTranscoder.SessionNotFoundException ex)
        {
            return NotFound(ex.Message);
        }
        catch (InvalidOperationException ex)
        {
            return StatusCode(StatusCodes.Status502BadGateway, ex.Message);
        }
    }

    /// <summary>Instant exact où démarrera une lecture demandée à <paramref name="time"/> s (image clé précédente en copie vidéo).</summary>
    [HttpGet("stream/{id:regex(^[[0-9a-f]]{{32}}$)}/seek")]
    public async Task<ActionResult<StreamSeekDto>> StreamSeek(string id, [FromQuery, Range(0, 1_000_000)] double time, CancellationToken cancellationToken)
    {
        try
        {
            return new StreamSeekDto(await transcoder.SeekPoint(id, time, cancellationToken));
        }
        catch (StreamTranscoder.SessionNotFoundException ex)
        {
            return NotFound(ex.Message);
        }
        catch (InvalidOperationException ex)
        {
            return StatusCode(StatusCodes.Status502BadGateway, ex.Message);
        }
    }

    /// <summary>
    /// Flux MP4 fragmenté à partir de <paramref name="start"/> s avec la piste audio <paramref name="audio"/>.
    /// <paramref name="play"/> (choisi par le client) identifie cette lecture pour récupérer ses sous-titres.
    /// </summary>
    [HttpGet("stream/{id:regex(^[[0-9a-f]]{{32}}$)}/play")]
    public async Task StreamPlay(
        string id,
        [FromQuery, Range(0, 1_000_000)] double start,
        [FromQuery, Range(0, 100)] int audio,
        [FromQuery, Required, RegularExpression("^[A-Za-z0-9-]{8,64}$")] string play)
    {
        if (!ModelState.IsValid)
        {
            Response.StatusCode = StatusCodes.Status400BadRequest;
            return;
        }

        try
        {
            StreamTranscoder.TranscodeOptions options = await playback.TranscodeOptions(HttpContext.RequestAborted);
            await transcoder.Play(HttpContext, id, start, audio, play, options);
        }
        catch (StreamTranscoder.SessionNotFoundException ex) when (!Response.HasStarted)
        {
            Response.StatusCode = StatusCodes.Status404NotFound;
            await Response.WriteAsync(ex.Message);
        }
        catch (InvalidOperationException ex) when (!Response.HasStarted)
        {
            logger.LogWarning(ex, "Lecture web impossible.");
            Response.StatusCode = StatusCodes.Status502BadGateway;
            await Response.WriteAsync(ex.Message);
        }
        catch (OperationCanceledException) when (HttpContext.RequestAborted.IsCancellationRequested)
        {
        }
    }

    /// <summary>État en direct de la conversion (débit, vitesse d'ffmpeg) ; 404 si cette lecture a été remplacée.</summary>
    [HttpGet("stream/{id:regex(^[[0-9a-f]]{{32}}$)}/stats")]
    public ActionResult<StreamStatsDto> StreamStats(
        string id,
        [FromQuery, Required, RegularExpression("^[A-Za-z0-9-]{8,64}$")] string play)
    {
        try
        {
            StreamStatsDto? stats = transcoder.GetStats(id, play);
            return stats is null ? NotFound() : stats;
        }
        catch (StreamTranscoder.SessionNotFoundException ex)
        {
            return NotFound(ex.Message);
        }
    }

    /// <summary>Sous-titres WebVTT extraits jusqu'ici pour une lecture ; 404 si cette lecture a été remplacée.</summary>
    [HttpGet("stream/{id:regex(^[[0-9a-f]]{{32}}$)}/subtitles/{track:int}")]
    public async Task<ActionResult<StreamSubtitlesDto>> StreamSubtitles(
        string id,
        [Range(0, 100)] int track,
        [FromQuery, Required, RegularExpression("^[A-Za-z0-9-]{8,64}$")] string play,
        CancellationToken cancellationToken)
    {
        try
        {
            StreamSubtitlesDto? result = await transcoder.GetSubtitles(id, play, track, cancellationToken);
            return result is null ? NotFound() : result;
        }
        catch (StreamTranscoder.SessionNotFoundException ex)
        {
            return NotFound(ex.Message);
        }
    }
}
