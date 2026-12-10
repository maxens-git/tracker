using Microsoft.EntityFrameworkCore;
using Tracker.Data;
using Tracker.Models;

namespace Tracker.Services;

public class SystemLogWriterService(
    SystemLogQueue queue,
    IServiceScopeFactory scopeFactory) : BackgroundService
{
    private const int BatchSize = 50;
    private static readonly TimeSpan FlushInterval = TimeSpan.FromSeconds(2);
    private static readonly TimeSpan Retention = TimeSpan.FromDays(30);
    private static readonly TimeSpan CleanupInterval = TimeSpan.FromMinutes(10);
    // Plafond de lignes : la rétention par date seule ne suffit pas en cas de rafale de logs.
    private const int MaxRows = 100_000;
    private const int DeleteChunkSize = 10_000;

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        List<SystemLogWrite> batch = new(BatchSize);
        DateTime nextCleanup = DateTime.UtcNow.AddMinutes(10);

        while (!stoppingToken.IsCancellationRequested)
        {
            try
            {
                // En cas d'échec, réessayer le lot existant même si aucun nouveau
                // log n'arrive. Ne pas laisser le lot grandir à chaque tentative.
                if (batch.Count == 0)
                {
                    SystemLogWrite first = await queue.ReadAsync(stoppingToken);
                    batch.Add(first);
                }

                while (batch.Count < BatchSize && queue.TryRead(out SystemLogWrite log))
                {
                    batch.Add(log);
                }

                await Task.Delay(FlushInterval, stoppingToken);

                while (batch.Count < BatchSize && queue.TryRead(out SystemLogWrite log))
                {
                    batch.Add(log);
                }

                await Flush(batch, stoppingToken);

                if (DateTime.UtcNow >= nextCleanup)
                {
                    await Cleanup(stoppingToken);
                    nextCleanup = DateTime.UtcNow.Add(CleanupInterval);
                }
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
            {
                break;
            }
            catch
            {
                try
                {
                    await Task.Delay(FlushInterval, stoppingToken);
                }
                catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
                {
                    break;
                }
            }
        }

        // Une base indisponible ne doit pas bloquer ni faire échouer l'arrêt de l'hôte.
        using var shutdownTimeout = new CancellationTokenSource(TimeSpan.FromSeconds(5));
        try
        {
            while (!shutdownTimeout.IsCancellationRequested)
            {
                while (batch.Count < BatchSize && queue.TryRead(out var log))
                    batch.Add(log);
                if (batch.Count == 0)
                    break;
                await Flush(batch, shutdownTimeout.Token);
            }
        }
        catch
        {
            // Best effort uniquement à l'arrêt ; la console garde les logs originaux.
        }
    }

    private async Task Flush(List<SystemLogWrite> batch, CancellationToken cancellationToken)
    {
        if (batch.Count == 0)
            return;

        using IServiceScope scope = scopeFactory.CreateScope();
        ApiDbContext context = scope.ServiceProvider.GetRequiredService<ApiDbContext>();

        context.SystemLogEntries.AddRange(batch.Select(ToEntry));
        await context.SaveChangesAsync(cancellationToken);
        batch.Clear();
    }

    private async Task Cleanup(CancellationToken cancellationToken)
    {
        using IServiceScope scope = scopeFactory.CreateScope();
        ApiDbContext context = scope.ServiceProvider.GetRequiredService<ApiDbContext>();
        DateTime cutoff = DateTime.UtcNow.Subtract(Retention);

        await context.SystemLogEntries
            .Where(log => log.CreatedAt < cutoff)
            .ExecuteDeleteAsync(cancellationToken);

        // Id auto-incrémenté : garder les MaxRows plus récents, supprimer le reste par
        // tranches pour ne pas verrouiller la table trop longtemps.
        int? threshold = await context.SystemLogEntries
            .OrderByDescending(log => log.Id)
            .Skip(MaxRows)
            .Select(log => (int?)log.Id)
            .FirstOrDefaultAsync(cancellationToken);
        if (threshold is null)
            return;

        int? minId = await context.SystemLogEntries
            .MinAsync(log => (int?)log.Id, cancellationToken);
        for (int from = minId ?? threshold.Value; from <= threshold.Value; from += DeleteChunkSize)
        {
            int to = Math.Min(from + DeleteChunkSize - 1, threshold.Value);
            await context.SystemLogEntries
                .Where(log => log.Id >= from && log.Id <= to)
                .ExecuteDeleteAsync(cancellationToken);
        }
    }

    private static SystemLogEntry ToEntry(SystemLogWrite log) =>
        new()
        {
            CreatedAt = log.CreatedAt,
            Level = log.Level,
            Category = log.Category,
            Message = log.Message,
            Exception = log.Exception,
            EventId = log.EventId,
            TraceId = log.TraceId,
            Method = log.Method,
            Path = log.Path,
            StatusCode = log.StatusCode,
            ElapsedMs = log.ElapsedMs,
        };
}
