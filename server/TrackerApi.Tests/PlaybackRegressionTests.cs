using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging.Abstractions;
using Tracker.Models;
using Tracker.Dtos;
using Tracker.Services;

namespace Tracker.Tests;

public class PlaybackRegressionTests
{
    private const string Magnet = "magnet:?xt=urn:btih:abc";

    private static PlaybackService Service(TestDatabase db) => new(
        db.Context,
        new AllDebridService(new HttpClient(), db.Context, NullLogger<AllDebridService>.Instance),
        new UserMediaService(db.Context),
        new WatchHistoryService(db.Context),
        new ActivityService(db.Context),
        new ProwlarrService(new HttpClient(), db.Context, NullLogger<ProwlarrService>.Instance),
        new StreamTranscoder(new Microsoft.Extensions.Configuration.ConfigurationBuilder().Build(), NullLogger<StreamTranscoder>.Instance),
        NullLogger<PlaybackService>.Instance);

    private static SavePlaybackProgressDto Movie(double position, double duration = 6000, string file = "Film.mkv") =>
        new(TmdbId: 603, MediaType: "movie", SeasonNumber: null, EpisodeNumber: null,
            PositionSeconds: position, DurationSeconds: duration, Magnet: Magnet, FileName: file, Title: "Film");

    private static SavePlaybackProgressDto Episode(int season, int episode, double position, double duration = 2400) =>
        new(TmdbId: 1399, MediaType: "tv", SeasonNumber: season, EpisodeNumber: episode,
            PositionSeconds: position, DurationSeconds: duration, Magnet: Magnet, FileName: $"Show.S{season:00}E{episode:00}.mkv");

    [Fact]
    public async Task SavingProgressUpsertsOneRowPerMovie()
    {
        await using var db = new TestDatabase();
        var service = Service(db);

        await service.Save(Movie(100), default);
        var result = await service.Save(Movie(2500), default);

        Assert.False(result.MarkedSeen);
        var row = await db.Context.PlaybackProgress.SingleAsync();
        Assert.Equal(2500, row.PositionSeconds);
        Assert.Null(result.Progress.SeasonNumber);
        Assert.Empty(await db.Context.UserMedia.ToListAsync());
    }

    [Fact]
    public async Task EnteringTheEndWindowLogsExactlyOneMovieWatch()
    {
        await using var db = new TestDatabase();
        var service = Service(db);

        var first = await service.Save(Movie(5800), default);
        var again = await service.Save(Movie(5900), default);

        Assert.True(first.MarkedSeen);
        Assert.False(again.MarkedSeen);
        Assert.True(again.Progress.Completed);
        var media = await db.Context.UserMedia.SingleAsync();
        Assert.True(media.Seen);
        Assert.Equal(1, media.WatchCount);
        Assert.Single(await db.Context.UserMediaWatchEvents.ToListAsync());
    }

    [Fact]
    public async Task EpisodeIsMarkedSeenOnlyInTheEndWindow()
    {
        await using var db = new TestDatabase();
        var service = Service(db);

        // 45 min : zone de fin = 4 % = 108 s. À 90 % (4 min 30 restantes), pas encore vu.
        var ninetyPercent = await service.Save(Episode(1, 1, 2430, duration: 2700), default);
        var beforeWindow = await service.Save(Episode(1, 1, 2590, duration: 2700), default);
        var inWindow = await service.Save(Episode(1, 1, 2600, duration: 2700), default);

        Assert.False(ninetyPercent.MarkedSeen);
        Assert.False(beforeWindow.MarkedSeen);
        Assert.True(inWindow.MarkedSeen);
        // Bornes : au moins 1 minute (épisode court), au plus 5 minutes (film long).
        Assert.Equal(60, PlaybackService.EndWindowSeconds(1200));
        Assert.Equal(300, PlaybackService.EndWindowSeconds(10800));
    }

    [Fact]
    public async Task RestartingAFinishedMovieCountsARewatch()
    {
        await using var db = new TestDatabase();
        var service = Service(db);

        await service.Save(Movie(5800), default);
        var restarted = await service.Save(Movie(30), default);
        var finishedAgain = await service.Save(Movie(5850), default);

        Assert.False(restarted.Progress.Completed);
        Assert.True(finishedAgain.MarkedSeen);
        Assert.Equal(2, (await db.Context.UserMedia.SingleAsync()).WatchCount);
    }

    [Fact]
    public async Task FinishingAnEpisodeMarksOnlyThatEpisodeSeen()
    {
        await using var db = new TestDatabase();
        var service = Service(db);

        await service.Save(Episode(1, 1, 2320), default);
        await service.Save(Episode(1, 2, 600), default);

        var seen = await db.Context.UserEpisodes.Where(e => e.Seen).ToListAsync();
        var only = Assert.Single(seen);
        Assert.Equal((1, 1), (only.SeasonNumber, only.EpisodeNumber));
        Assert.Equal(2, await db.Context.PlaybackProgress.CountAsync());
        var inProgress = Assert.Single(await service.GetInProgress(10, default));
        Assert.Equal(2, inProgress.EpisodeNumber);
    }

    [Fact]
    public async Task EpisodeProgressRequiresSeasonAndEpisode()
    {
        await using var db = new TestDatabase();
        var dto = Episode(1, 1, 10) with { EpisodeNumber = null };

        await Assert.ThrowsAsync<InvalidOperationException>(() => Service(db).Save(dto, default));
    }

    private static readonly DebridFileDto[] PackFiles =
    [
        new("Show.S01E02.1080p.mkv", 2_000, "l2"),
        new("Show.S01E01.1080p.mkv", 1_900, "l1"),
        new("Show.S01E03-E04.1080p.mkv", 3_000, "l34"),
    ];

    [Theory]
    [InlineData(1, 1, "l1")]
    [InlineData(1, 2, "l2")]
    [InlineData(1, 4, "l34")]
    [InlineData(2, 1, null)]
    public void PickFileFindsTheRequestedEpisodeInASeasonPack(int season, int episode, string? expected)
    {
        var picked = PlaybackService.PickFile(PackFiles, new StreamResolveRequestDto(Magnet, SeasonNumber: season, EpisodeNumber: episode));
        Assert.Equal(expected, picked?.Link);
    }

    [Fact]
    public void PickFilePrefersTheSavedFileNameThenTheLargestVideo()
    {
        Assert.Equal("l1", PlaybackService.PickFile(PackFiles, new StreamResolveRequestDto(Magnet, FileName: "Show.S01E01.1080p.mkv"))?.Link);
        Assert.Equal("l2", PlaybackService.PickFile(PackFiles, new StreamResolveRequestDto(Magnet))?.Link);
    }

    [Theory]
    [InlineData("Dossier/Show.s02e10.mkv", 2, 10, true)]
    [InlineData("Show 2x10 VOSTFR.mkv", 2, 10, true)]
    [InlineData("Show.S02E100.mkv", 2, 10, false)]
    [InlineData("Show.2160p.x265.mkv", 2, 10, false)]
    public void MatchesEpisodeUnderstandsCommonNamings(string file, int season, int episode, bool expected) =>
        Assert.Equal(expected, PlaybackService.MatchesEpisode(file, season, episode));

    // ── Lecture automatique : noms de release et classement ──────────────────

    [Theory]
    [InlineData("Dune.Part.Two.2024.MULTI.VFF.2160p.HDR.WEB-DL.x265-GRP", "2160p", true, "HEVC", "MULTI", "WEB-DL", false)]
    [InlineData("Dune Part Two (2024) TRUEFRENCH 1080p BluRay x264", "1080p", false, "H.264", "VF", "BluRay", false)]
    [InlineData("The.Bear.S03.VOSTFR.720p.WEBRip.x264", "720p", false, "H.264", "VOSTFR", "WEBRip", true)]
    [InlineData("The.Bear.S03E02.FRENCH.1080p.WEB.H265", "1080p", false, "HEVC", "VF", "WEBRip", false)]
    [InlineData("Some.Movie.2020.DVDRip", "480p", false, null, null, null, false)]
    public void ReleaseParserReadsCommonTags(string title, string? res, bool hdr, string? codec, string? lang, string? source, bool pack)
    {
        var info = ReleaseParser.Parse(title);
        Assert.Equal((res, hdr, codec, lang, source, pack),
            (info.Resolution, info.Hdr, info.Codec, info.Language, info.Source, info.SeasonPack));
    }

    [Fact]
    public void ReleaseParserDoesNotMistakeWordsForTags()
    {
        var info = ReleaseParser.Parse("Avatar.The.Way.of.Water.2022.MULTi.1080p");
        Assert.Null(info.Codec);   // « Avatar » ne contient pas « avc » isolé
        Assert.Equal("MULTI", info.Language);
        Assert.Null(ReleaseParser.PackSeason("Seven.1995.1080p"));
        Assert.Equal(2, ReleaseParser.PackSeason("Show.Saison.2.FRENCH.1080p"));
    }

    private static TorrentResultDto Torrent(string title, int seeders = 10) =>
        new(title, 1_000, seeders, 0, "idx", "magnet:?xt=urn:btih:" + title.GetHashCode(), null, null);

    [Fact]
    public void RankFavoursPreferredQualityAndLanguageThenSeeders()
    {
        var request = new AutoPlayRequestDto(1, "movie", "Film", "2024");
        var ranked = PlaybackService.Rank([
            Torrent("Film.2024.VOSTFR.1080p", seeders: 500),
            Torrent("Film.2024.MULTI.2160p", seeders: 50),
            Torrent("Film.2024.MULTI.1080p", seeders: 20),
            Torrent("Film.2024.FRENCH.1080p", seeders: 5),
        ], request, preferredQuality: "1080p", preferredLanguage: "VF");

        Assert.Equal(
            ["Film.2024.FRENCH.1080p", "Film.2024.MULTI.1080p", "Film.2024.VOSTFR.1080p", "Film.2024.MULTI.2160p"],
            ranked.Select(r => r.Title));
    }

    [Fact]
    public void RankKeepsOnlyReleasesContainingTheEpisode()
    {
        var request = new AutoPlayRequestDto(1, "tv", "Show", SeasonNumber: 2, EpisodeNumber: 3);
        var ranked = PlaybackService.Rank([
            Torrent("Show.S02E04.1080p"),
            Torrent("Show.S01.1080p"),
            Torrent("Show.S02.1080p"),
            Torrent("Show.S02E03.1080p"),
        ], request, null, null);

        Assert.Equal(["Show.S02E03.1080p", "Show.S02.1080p"], ranked.Select(r => r.Title));
    }

    [Theory]
    [InlineData("Meurtres au paradis", "Death in Paradise", "Death in Paradise")]
    [InlineData("Le Fabuleux Destin d'Amélie Poulain", "Le Fabuleux Destin d'Amélie Poulain", "Le Fabuleux Destin d'Amélie Poulain")]
    [InlineData("Demon Slayer", "鬼滅の刃", "Demon Slayer")]
    [InlineData("Squid Game", "오징어 게임", "Squid Game")]
    [InlineData("Dune", null, "Dune")]
    [InlineData("Dune", "  ", "Dune")]
    public void SearchTitlePrefersALatinOriginalTitle(string title, string? original, string expected) =>
        Assert.Equal(expected, PlaybackService.SearchTitle(title, original));
}
