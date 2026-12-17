using Microsoft.AspNetCore.Mvc;
using Tracker.Dtos;
using Tracker.Services;

namespace Tracker.Controllers;

[ApiController]
[Route("api/[controller]")]
public class StatsController(StatsService statsService) : ControllerBase
{
    [HttpGet]
    public async Task<ActionResult<StatsDto>> Get() => await statsService.GetStats();

    [HttpGet("genres-by-list")]
    public Task<List<StatsListGenresDto>> GenresByList() => statsService.GenresByList();
}
