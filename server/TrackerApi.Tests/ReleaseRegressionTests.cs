using System.Net;
using System.Reflection;
using System.Text;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Caching.Memory;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;
using Tracker.Data;
using Tracker.Models;
using Tracker.Services;

namespace Tracker.Tests;

public class ReleaseRegressionTests
{
    [Fact]
    public async Task TimedOutNotificationIsRetriedInTheSameDayWithoutDuplicatingSuccessfulSends()
    {
        await using var db = new TestDatabase();
        db.Context.Settings.Add(NotificationSettings());
        await Track(db.Context, 42, MediaType.Movie, "Film");

        int sends = 0;
        using var tmdb = new HttpClient(new StubHandler((_, _) => Json(new
        {
            title = "Film", release_date = Today().ToString("yyyy-MM-dd")
        })));
        using var ntfy = new HttpClient(new StubHandler((_, _) =>
        {
            if (++sends == 1) throw new TaskCanceledException("Simulated HTTP timeout");
            return new HttpResponseMessage(HttpStatusCode.OK);
        }));
        using var provider = WorkerServices(db.Context, tmdb, ntfy);
        var worker = new ReleaseNotificationWorker(provider.GetRequiredService<IServiceScopeFactory>(), NullLogger<ReleaseNotificationWorker>.Instance);

        await Tick(worker);
        Assert.Empty(await db.Context.ReleaseNotifications.ToListAsync());
        await Tick(worker);
        await Tick(worker);

        Assert.Equal(2, sends);
        Assert.Single(await db.Context.ReleaseNotifications.ToListAsync());
    }

    [Fact]
    public async Task FailedSeasonAnnouncementIsNotMarkedKnownUntilItHasBeenSent()
    {
        await using var db = new TestDatabase();
        db.Context.Settings.Add(NotificationSettings());
        await Track(db.Context, 42, MediaType.Show, "Série");
        db.Context.KnownSeasons.Add(new(42, 1, "Saison 1", "2000-01-01", 10));
        await db.Context.SaveChangesAsync();
        using var tmdb = new HttpClient(new StubHandler((_, _) => Json(new
        {
            name = "Série",
            seasons = new[]
            {
                new { season_number = 1, name = "Saison 1", air_date = (string?)"2000-01-01", episode_count = 10 },
                new { season_number = 2, name = "Saison 2", air_date = (string?)null, episode_count = 10 }
            }
        })));
        int sends = 0;
        using var ntfy = new HttpClient(new StubHandler((_, _) =>
            new HttpResponseMessage(++sends == 1 ? HttpStatusCode.ServiceUnavailable : HttpStatusCode.OK)));
        using var provider = WorkerServices(db.Context, tmdb, ntfy);
        var worker = new ReleaseNotificationWorker(provider.GetRequiredService<IServiceScopeFactory>(), NullLogger<ReleaseNotificationWorker>.Instance);

        await Tick(worker);
        Assert.False(await db.Context.KnownSeasons.AnyAsync(s => s.SeasonNumber == 2));
        await Tick(worker);
        await Tick(worker);

        Assert.True(await db.Context.KnownSeasons.AnyAsync(s => s.SeasonNumber == 2));
        Assert.Equal(2, sends);
    }

    [Fact]
    public async Task TmdbFailureIsRetriedWhileOtherMediaContinueToBeNotified()
    {
        await using var db = new TestDatabase();
        db.Context.Settings.Add(NotificationSettings());
        await Track(db.Context, 41, MediaType.Movie, "Premier");
        await Track(db.Context, 42, MediaType.Movie, "Second");
        int failingRequests = 0;
        using var tmdb = new HttpClient(new StubHandler((request, _) =>
        {
            if (request.RequestUri!.AbsolutePath.EndsWith("/41") && ++failingRequests == 1)
                return new HttpResponseMessage(HttpStatusCode.ServiceUnavailable);
            return Json(new { title = "Film", release_date = Today().ToString("yyyy-MM-dd") });
        }));
        int sends = 0;
        using var ntfy = new HttpClient(new StubHandler((_, _) =>
        {
            sends++;
            return new HttpResponseMessage(HttpStatusCode.OK);
        }));
        using var provider = WorkerServices(db.Context, tmdb, ntfy);
        var worker = new ReleaseNotificationWorker(provider.GetRequiredService<IServiceScopeFactory>(), NullLogger<ReleaseNotificationWorker>.Instance);

        await Tick(worker);
        Assert.Equal(42, (await db.Context.ReleaseNotifications.SingleAsync()).TmdbId);
        await Tick(worker);
        await Tick(worker);

        Assert.Equal(2, sends);
        Assert.Equal(2, await db.Context.ReleaseNotifications.CountAsync());
    }

    [Fact]
    public async Task OngoingSeasonOlderThanThirtyDaysIncludesLaterEpisodes()
    {
        await using var db = new TestDatabase();
        DateOnly today = new(2026, 11, 13);
        var episode = new { season_number = 1, episode_number = 10, name = "Dix", air_date = today.ToString("yyyy-MM-dd") };
        using var http = new HttpClient(new StubHandler((request, _) =>
            request.RequestUri!.AbsolutePath.EndsWith("/season/1")
                ? Json(new { episodes = new[] { episode, new { season_number = 1, episode_number = 11, name = "Onze", air_date = today.AddDays(7).ToString("yyyy-MM-dd") } } })
                : Json(new
                {
                    name = "Série", next_episode_to_air = episode,
                    seasons = new[] { new { season_number = 1, air_date = today.AddDays(-70).ToString("yyyy-MM-dd") } }
                })));
        var service = new TmdbReleaseService(http, db.Context, Configuration(), NullLogger<TmdbReleaseService>.Instance);

        var releases = await service.GetUpcomingReleases(new(1, 42, MediaType.Show, "Série", null, DateTime.UtcNow), today, 14, CancellationToken.None);

        Assert.Equal(2, releases.Count);
        Assert.Contains(releases, release => release.ReleaseTitle.Contains("S01E11"));
    }

    [Fact]
    public async Task TmdbCancellationIsPropagated()
    {
        await using var db = new TestDatabase();
        using var cts = new CancellationTokenSource();
        using var http = new HttpClient(new StubHandler((_, token) =>
        {
            cts.Cancel();
            token.ThrowIfCancellationRequested();
            return Json(new { });
        }));
        var service = new TmdbReleaseService(http, db.Context, Configuration(), NullLogger<TmdbReleaseService>.Instance);

        await Assert.ThrowsAnyAsync<OperationCanceledException>(() =>
            service.GetUpcomingReleases(new(1, 42, MediaType.Movie, "Film", null, DateTime.UtcNow), Today(), 1, cts.Token));
    }

    [Fact]
    public async Task CalendarCacheReflectsTrackingChangesAndEscapesAndFoldsUnicodeTitles()
    {
        await using var db = new TestDatabase();
        string title = string.Concat(Enumerable.Repeat("Été 🎬 ", 30)) + "\r\nSuite\rEncore, fin;";
        using var http = new HttpClient(new StubHandler((_, _) => Json(new { title, release_date = Today().ToString("yyyy-MM-dd") })));
        using var cache = new MemoryCache(new MemoryCacheOptions());
        var config = Configuration();
        var tmdbService = new TmdbReleaseService(http, db.Context, config, NullLogger<TmdbReleaseService>.Instance);
        var service = new IcsCalendarService(Tracking(db.Context, tmdbService), tmdbService, cache, config);
        Assert.DoesNotContain("BEGIN:VEVENT", await service.BuildIcsAsync(CancellationToken.None));

        MediaListItem tracked = await Track(db.Context, 42, MediaType.Movie, "Film");
        string calendar = await service.BuildIcsAsync(CancellationToken.None);

        Assert.Contains("BEGIN:VEVENT", calendar);
        Assert.All(calendar.Split("\r\n"), line => Assert.True(Encoding.UTF8.GetByteCount(line) <= 75));
        Assert.Contains("\\nSuite\\nEncore\\, fin\\;", calendar.Replace("\r\n ", ""));
        Assert.DoesNotContain("\r", calendar.Replace("\r\n", ""));
        db.Context.MediaListItems.Remove(tracked);
        await db.Context.SaveChangesAsync();
        Assert.DoesNotContain("BEGIN:VEVENT", await service.BuildIcsAsync(CancellationToken.None));
    }

    [Fact]
    public async Task FailedCalendarFetchDoesNotCacheAnEmptyFeed()
    {
        await using var db = new TestDatabase();
        await Track(db.Context, 42, MediaType.Movie, "Film");
        int calls = 0;
        using var http = new HttpClient(new StubHandler((_, _) => ++calls == 1
            ? new HttpResponseMessage(HttpStatusCode.ServiceUnavailable)
            : Json(new { title = "Film", release_date = Today().ToString("yyyy-MM-dd") })));
        using var cache = new MemoryCache(new MemoryCacheOptions());
        var config = Configuration();
        var tmdbService = new TmdbReleaseService(http, db.Context, config, NullLogger<TmdbReleaseService>.Instance);
        var service = new IcsCalendarService(Tracking(db.Context, tmdbService), tmdbService, cache, config);

        await Assert.ThrowsAsync<HttpRequestException>(() => service.BuildIcsAsync(CancellationToken.None));
        Assert.Contains("BEGIN:VEVENT", await service.BuildIcsAsync(CancellationToken.None));
        Assert.Equal(2, calls);
    }

    [Fact]
    public async Task NotificationTitleWithNewlineIsEncodedAsSafeHeader()
    {
        string? header = null;
        using var http = new HttpClient(new StubHandler((request, _) =>
        {
            header = request.Headers.GetValues("Title").Single();
            return new HttpResponseMessage(HttpStatusCode.OK);
        }));
        var ntfy = new NtfyService(http, NullLogger<NtfyService>.Instance);
        await ntfy.SendReleaseNotification(NotificationSettings(),
            new(42, MediaType.Movie, "Title\r\ncontinued", "release", "Title", Today(), null), CancellationToken.None);

        Assert.StartsWith("=?UTF-8?B?", header);
        Assert.DoesNotContain("\r", header);
        Assert.DoesNotContain("\n", header);
    }

    [Fact]
    public async Task OnlyWatchlistMediaNotYetReleasedWhenAddedAreTracked()
    {
        await using var db = new TestDatabase();
        DateTime addedAt = new(2026, 6, 1, 12, 0, 0, DateTimeKind.Utc);
        await Track(db.Context, 1, MediaType.Movie, "Sorti avant l'ajout", new DateOnly(2026, 5, 1), addedAt);
        await Track(db.Context, 2, MediaType.Movie, "Sorti le jour de l'ajout", new DateOnly(2026, 6, 1), addedAt);
        await Track(db.Context, 3, MediaType.Movie, "Sorti après l'ajout", new DateOnly(2026, 7, 1), addedAt);
        await Track(db.Context, 4, MediaType.Show, "Date inconnue", null, addedAt);
        MediaListItem unresolved = await Track(db.Context, 5, MediaType.Movie, "Pas encore résolu", null, addedAt);
        unresolved.ReleaseDateCheckedAt = null;
        MediaList custom = new("Perso");
        db.Context.MediaLists.Add(custom);
        await db.Context.SaveChangesAsync();
        db.Context.MediaListItems.Add(new(custom.Id, 6, MediaType.Movie, title: "Autre liste")
            { ReleaseDate = new DateOnly(2099, 1, 1), ReleaseDateCheckedAt = DateTime.UtcNow });
        await db.Context.SaveChangesAsync();

        var tracked = await Tracking(db.Context).GetTracked();

        Assert.Equal([3, 4], tracked.Select(m => m.TmdbId).Order());
    }

    [Fact]
    public async Task ReleaseDatesOfWatchlistItemsAreResolvedFromTmdb()
    {
        await using var db = new TestDatabase();
        db.Context.Settings.Add(NotificationSettings());
        MediaListItem movie = await Track(db.Context, 41, MediaType.Movie, "Film", null, DateTime.UtcNow);
        MediaListItem show = await Track(db.Context, 42, MediaType.Show, "Série", null, DateTime.UtcNow);
        MediaListItem gone = await Track(db.Context, 43, MediaType.Movie, "Supprimé", null, DateTime.UtcNow);
        MediaListItem failing = await Track(db.Context, 44, MediaType.Movie, "Erreur", null, DateTime.UtcNow);
        foreach (MediaListItem item in new[] { movie, show, gone, failing }) item.ReleaseDateCheckedAt = null;
        await db.Context.SaveChangesAsync();
        using var tmdb = new HttpClient(new StubHandler((request, _) => request.RequestUri!.AbsolutePath switch
        {
            var p when p.EndsWith("/movie/41") => Json(new { release_date = "2099-03-04" }),
            var p when p.EndsWith("/tv/42") => Json(new { first_air_date = "" }),
            var p when p.EndsWith("/movie/43") => new HttpResponseMessage(HttpStatusCode.NotFound),
            _ => new HttpResponseMessage(HttpStatusCode.ServiceUnavailable)
        }));
        using var ntfy = new HttpClient(new StubHandler((_, _) => new HttpResponseMessage(HttpStatusCode.OK)));
        using var provider = WorkerServices(db.Context, tmdb, ntfy);
        var worker = new WatchlistReleaseDateWorker(provider.GetRequiredService<IServiceScopeFactory>(), NullLogger<WatchlistReleaseDateWorker>.Instance);

        Assert.Equal(3, await worker.ResolvePending(CancellationToken.None));

        var items = await db.Context.MediaListItems.AsNoTracking().ToDictionaryAsync(i => i.TmdbId);
        Assert.Equal(new DateOnly(2099, 3, 4), items[41].ReleaseDate);
        Assert.Null(items[42].ReleaseDate);
        Assert.NotNull(items[42].ReleaseDateCheckedAt);
        Assert.False(ReleaseTrackingService.IsTracked(items[43]));
        Assert.Null(items[44].ReleaseDateCheckedAt);
        // Seul l'élément en erreur est retenté ; la série sans date attend la revérification quotidienne.
        Assert.Equal(0, await worker.ResolvePending(CancellationToken.None));
    }

    [Fact]
    public async Task ShowStillAiringWhenAddedIsTrackedAndOlderShowsAreRechecked()
    {
        await using var db = new TestDatabase();
        db.Context.Settings.Add(NotificationSettings());
        // Série en cours ajoutée aujourd'hui (première diffusion en 2015), série terminée,
        // et série en cours déjà résolue avec l'ancienne règle (non suivie) il y a deux jours.
        MediaListItem airing = await Track(db.Context, 50, MediaType.Show, "En cours", null, DateTime.UtcNow);
        MediaListItem ended = await Track(db.Context, 51, MediaType.Show, "Terminée", null, DateTime.UtcNow);
        MediaListItem stale = await Track(db.Context, 52, MediaType.Show, "Ancienne", new DateOnly(2015, 1, 1),
            DateTime.UtcNow.AddDays(-10));
        airing.ReleaseDateCheckedAt = null;
        ended.ReleaseDateCheckedAt = null;
        stale.ReleaseDateCheckedAt = DateTime.UtcNow.AddDays(-2);
        await db.Context.SaveChangesAsync();
        Assert.False(ReleaseTrackingService.IsTracked(stale));

        using var tmdb = new HttpClient(new StubHandler((request, _) => request.RequestUri!.AbsolutePath switch
        {
            var p when p.EndsWith("/tv/50") => Json(new
            {
                first_air_date = "2015-01-01", status = "Returning Series", in_production = true,
                next_episode_to_air = new { season_number = 4, episode_number = 3, air_date = "2099-01-08" }
            }),
            var p when p.EndsWith("/tv/51") => Json(new { first_air_date = "2015-01-01", status = "Ended", in_production = false }),
            var p when p.EndsWith("/tv/52") => Json(new { first_air_date = "2015-01-01", status = "Returning Series" }),
            _ => new HttpResponseMessage(HttpStatusCode.ServiceUnavailable)
        }));
        using var ntfy = new HttpClient(new StubHandler((_, _) => new HttpResponseMessage(HttpStatusCode.OK)));
        using var provider = WorkerServices(db.Context, tmdb, ntfy);
        var worker = new WatchlistReleaseDateWorker(provider.GetRequiredService<IServiceScopeFactory>(), NullLogger<WatchlistReleaseDateWorker>.Instance);

        Assert.Equal(3, await worker.ResolvePending(CancellationToken.None));

        var tracked = (await Tracking(db.Context).GetTracked()).Select(t => t.TmdbId).ToHashSet();
        Assert.Contains(50, tracked);
        Assert.Contains(52, tracked);
        Assert.DoesNotContain(51, tracked);
        // Tout vient d'être vérifié : rien à revoir avant demain.
        Assert.Equal(0, await worker.ResolvePending(CancellationToken.None));
    }

    [Fact]
    public async Task AddingToWatchlistResolvesTheReleaseDateImmediately()
    {
        await using var db = new TestDatabase();
        db.Context.Settings.Add(NotificationSettings());
        await db.Context.SaveChangesAsync();
        using var http = new HttpClient(new StubHandler((_, _) => Json(new { release_date = "2099-05-06" })));
        var tmdbService = new TmdbReleaseService(http, db.Context, Configuration(), NullLogger<TmdbReleaseService>.Instance);
        var controller = new Tracker.Controllers.MediaController(db.Context, new UserMediaService(db.Context),
            new ActivityService(db.Context), new WatchHistoryService(db.Context), Tracking(db.Context, tmdbService))
        {
            ControllerContext = new() { HttpContext = new Microsoft.AspNetCore.Http.DefaultHttpContext() }
        };

        await controller.AddToWatchlist(42, "movie", new() { Title = "Film" });

        var tracked = Assert.Single(await Tracking(db.Context).GetTracked());
        Assert.Equal(42, tracked.TmdbId);
        Assert.Equal(new DateOnly(2099, 5, 6), (await db.Context.MediaListItems.SingleAsync()).ReleaseDate);
    }

    /// <summary>Service de suivi ; sans TMDB fourni, aucune clé n'est configurée (aucun appel réseau).</summary>
    internal static ReleaseTrackingService Tracking(ApiDbContext context, TmdbReleaseService? tmdb = null) =>
        new(context, tmdb ?? new TmdbReleaseService(new HttpClient(), context, new ConfigurationBuilder().Build(),
            NullLogger<TmdbReleaseService>.Instance), NullLogger<ReleaseTrackingService>.Instance);

    /// <summary>Ajoute un média à la watchlist avec une date de sortie déjà résolue (inconnue par défaut).</summary>
    private static async Task<MediaListItem> Track(ApiDbContext context, int tmdbId, MediaType type, string title,
        DateOnly? releaseDate = null, DateTime? addedAt = null)
    {
        MediaList? watchlist = await context.MediaLists.FirstOrDefaultAsync(l => l.IsSystem && l.Name == SystemLists.Watchlist);
        if (watchlist == null)
        {
            watchlist = new MediaList(SystemLists.Watchlist, isSystem: true);
            context.MediaLists.Add(watchlist);
            await context.SaveChangesAsync();
        }
        MediaListItem item = new(watchlist.Id, tmdbId, type, title: title)
        {
            ReleaseDate = releaseDate,
            ReleaseDateCheckedAt = DateTime.UtcNow,
            AddedAt = addedAt ?? DateTime.UtcNow
        };
        context.MediaListItems.Add(item);
        await context.SaveChangesAsync();
        return item;
    }

    private static DateOnly Today() => DateOnly.FromDateTime(DateTime.Now);

    private static AppSettings NotificationSettings() => new()
    {
        NtfyEnabled = true, NtfyUrl = "https://ntfy.invalid", NtfyTopic = "releases",
        NotificationHour = 0, NotificationMinute = 0, TmdbApiKey = "test-key"
    };

    private static IConfiguration Configuration() => new ConfigurationBuilder()
        .AddInMemoryCollection(new Dictionary<string, string?> { ["TMDB:ApiKey"] = "test-key" }).Build();

    private static ServiceProvider WorkerServices(ApiDbContext context, HttpClient tmdb, HttpClient ntfy)
    {
        var services = new ServiceCollection();
        services.AddScoped(_ => new ApiDbContext(new DbContextOptionsBuilder<ApiDbContext>()
            .UseSqlite(context.Database.GetDbConnection()).Options));
        services.AddScoped(sp => new TmdbReleaseService(tmdb, sp.GetRequiredService<ApiDbContext>(), Configuration(), NullLogger<TmdbReleaseService>.Instance));
        services.AddScoped(_ => new NtfyService(ntfy, NullLogger<NtfyService>.Instance));
        services.AddScoped<ReleaseTrackingService>();
        services.AddLogging();
        return services.BuildServiceProvider();
    }

    private static Task Tick(ReleaseNotificationWorker worker) =>
        (Task)typeof(ReleaseNotificationWorker).GetMethod("Tick", BindingFlags.Instance | BindingFlags.NonPublic)!
            .Invoke(worker, [CancellationToken.None])!;

    private static HttpResponseMessage Json(object body) => new(HttpStatusCode.OK)
    {
        Content = new StringContent(JsonSerializer.Serialize(body), Encoding.UTF8, "application/json")
    };

    private sealed class StubHandler(Func<HttpRequestMessage, CancellationToken, HttpResponseMessage> respond) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken) =>
            Task.FromResult(respond(request, cancellationToken));
    }
}
