namespace Tracker.ModelsDTO;

public record TrackedMediaDto(
    int Id,
    int TmdbId,
    string MediaType,
    string Title,
    string? PosterPath,
    DateTime AddedAt);
