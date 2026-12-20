using FoodDriveHQ.Messaging.Delivery;
using FoodDriveHQ.Messaging.Operations;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

namespace FoodDriveHQ.Messaging;

/// <summary>
/// The outbox worker (0007 D4, 0012), running in the app. It keeps nothing that must survive:
/// if the app stops mid-send, the lease runs out and a worker retries later. Several app
/// instances can each run one; leases keep them apart.
///
/// Each round: take back leases that ran out, mark expired messages, then claim, send and record
/// messages one at a time until none is ready. Each step is its own scope and transaction.
/// </summary>
internal sealed class OutboxWorker(
    IServiceScopeFactory scopes, IEmailSender sender, IOptions<MessagingOptions> options, TimeProvider time, ILogger<OutboxWorker> logger)
    : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        if (!sender.IsConfigured)
        {
            Log.EmailSwitchedOff(logger);
            return;
        }

        while (!stoppingToken.IsCancellationRequested)
        {
            try
            {
                await RunRoundAsync(stoppingToken).ConfigureAwait(false);
            }
            catch (Exception e) when (!stoppingToken.IsCancellationRequested)
            {
                // Database down, for example. Whatever was claimed is retried once its lease runs out.
                Log.RoundFailed(logger, e, options.Value.PollInterval);
            }

            try
            {
                await Task.Delay(options.Value.PollInterval, time, stoppingToken).ConfigureAwait(false);
            }
            catch (OperationCanceledException)
            {
                return;
            }
        }
    }

    internal async Task RunRoundAsync(CancellationToken cancellationToken)
    {
        await InScopeAsync<ExpireLease, int>(op => op.HandleRunOutAsync(cancellationToken)).ConfigureAwait(false);
        await InScopeAsync<MarkExpired, int>(op => op.HandleAllAsync(cancellationToken)).ConfigureAwait(false);

        while (!cancellationToken.IsCancellationRequested
            && await InScopeAsync<ClaimMessage, Lease?>(op => op.HandleAsync(cancellationToken)).ConfigureAwait(false) is { } lease)
        {
            var result = await InScopeAsync<SendMessage, SendResult?>(op => op.HandleAsync(lease, cancellationToken)).ConfigureAwait(false);
            if (result is null)
            {
                // Lease gone or message expired: drop it, as a crash before sending would.
                continue;
            }

            var recorded = await InScopeAsync<RecordOutcome, bool>(op => op.HandleAsync(lease, result, cancellationToken)).ConfigureAwait(false);
            if (!recorded)
            {
                Log.LostLease(logger, lease.MessageId, result.Answer);
            }
            else if (result.Answer != SendAnswer.Delivered)
            {
                Log.NotDelivered(logger, lease.MessageId, lease.Attempt, result.Answer, result.Error);
            }
        }
    }

    private async Task<TResult> InScopeAsync<TOperation, TResult>(Func<TOperation, Task<TResult>> run)
        where TOperation : notnull
    {
        var scope = scopes.CreateAsyncScope();
        await using (scope.ConfigureAwait(false))
        {
            return await run(scope.ServiceProvider.GetRequiredService<TOperation>()).ConfigureAwait(false);
        }
    }
}
