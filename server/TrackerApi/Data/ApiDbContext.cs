using Microsoft.EntityFrameworkCore;
using Tracker.Models;

namespace Tracker.Data;

public class ApiDbContext : DbContext
{
    public ApiDbContext(DbContextOptions<ApiDbContext> options) : base(options)
    {
    }

    public DbSet<UserMedia> UserMedia { get; set; } = null!;
    public DbSet<UserEpisode> UserEpisodes { get; set; } = null!;
    public DbSet<UserMediaWatchEvent> UserMediaWatchEvents { get; set; } = null!;
    public DbSet<UserEpisodeWatchEvent> UserEpisodeWatchEvents { get; set; } = null!;
    public DbSet<MediaList> MediaLists { get; set; } = null!;
    public DbSet<MediaListItem> MediaListItems { get; set; } = null!;
    public DbSet<ActivityEvent> ActivityEvents { get; set; } = null!;
    public DbSet<AppSettings> Settings { get; set; } = null!;
    public DbSet<ReleaseNotification> ReleaseNotifications { get; set; } = null!;
    public DbSet<KnownSeason> KnownSeasons { get; set; } = null!;
    public DbSet<SystemLogEntry> SystemLogEntries { get; set; } = null!;
    public DbSet<TorrentBookmark> TorrentBookmarks { get; set; } = null!;
    public DbSet<FavoriteTheater> FavoriteTheaters { get; set; } = null!;
    public DbSet<PlaybackProgress> PlaybackProgress { get; set; } = null!;

    protected override void OnModelCreating(ModelBuilder modelBuilder)
    {
        base.OnModelCreating(modelBuilder);

        modelBuilder.Entity<UserMedia>()
            .HasIndex(m => new { m.TmdbId, m.MediaType })
            .IsUnique();

        modelBuilder.Entity<UserEpisode>()
            .HasIndex(e => new { e.ShowTmdbId, e.SeasonNumber, e.EpisodeNumber })
            .IsUnique();

        modelBuilder.Entity<UserMediaWatchEvent>()
            .HasOne(w => w.UserMedia)
            .WithMany(m => m.WatchEvents)
            .HasForeignKey(w => w.UserMediaId)
            .OnDelete(DeleteBehavior.Cascade);

        modelBuilder.Entity<UserMediaWatchEvent>()
            .HasIndex(w => w.UserMediaId);

        modelBuilder.Entity<UserMediaWatchEvent>()
            .HasIndex(w => w.WatchedAt);

        modelBuilder.Entity<UserEpisodeWatchEvent>()
            .HasOne(w => w.UserEpisode)
            .WithMany(e => e.WatchEvents)
            .HasForeignKey(w => w.UserEpisodeId)
            .OnDelete(DeleteBehavior.Cascade);

        modelBuilder.Entity<UserEpisodeWatchEvent>()
            .HasIndex(w => w.UserEpisodeId);

        modelBuilder.Entity<UserEpisodeWatchEvent>()
            .HasIndex(w => w.WatchedAt);

        modelBuilder.Entity<MediaList>()
            .HasIndex(ml => ml.Name)
            .IsUnique();

        modelBuilder.Entity<MediaListItem>()
            .HasIndex(i => new { i.MediaListId, i.TmdbId, i.MediaType })
            .IsUnique();

        modelBuilder.Entity<MediaListItem>()
            .HasOne(i => i.MediaList)
            .WithMany(ml => ml.Items)
            .HasForeignKey(i => i.MediaListId)
            .OnDelete(DeleteBehavior.Cascade);

        modelBuilder.Entity<ActivityEvent>()
            .HasIndex(e => e.CreatedAt);

        modelBuilder.Entity<ReleaseNotification>()
            .HasIndex(n => new { n.TmdbId, n.MediaType, n.ReleaseKey })
            .IsUnique();

        modelBuilder.Entity<KnownSeason>()
            .HasIndex(s => new { s.TmdbId, s.SeasonNumber })
            .IsUnique();

        modelBuilder.Entity<SystemLogEntry>()
            .HasIndex(log => log.CreatedAt);

        modelBuilder.Entity<SystemLogEntry>()
            .HasIndex(log => log.Level);

        modelBuilder.Entity<TorrentBookmark>()
            .HasIndex(b => b.InfoHash)
            .IsUnique();

        modelBuilder.Entity<FavoriteTheater>()
            .HasIndex(f => f.Code)
            .IsUnique();

        modelBuilder.Entity<PlaybackProgress>()
            .HasIndex(p => new { p.TmdbId, p.MediaType, p.SeasonNumber, p.EpisodeNumber })
            .IsUnique();

        modelBuilder.Entity<PlaybackProgress>()
            .HasIndex(p => p.UpdatedAt);
    }
}
