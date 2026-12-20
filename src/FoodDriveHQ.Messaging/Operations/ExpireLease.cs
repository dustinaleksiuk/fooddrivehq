using FoodDriveHQ.Messaging.Data;
using Microsoft.EntityFrameworkCore;

namespace FoodDriveHQ.Messaging.Operations;

/// <summary>
/// A lease is taken back (its holder crashed or is too slow): the message is retried or, after
/// its last attempt, marked failed. Spec: <c>expireLease</c> (messaging.qnt; 0012).
///
/// The spec lets this happen at any moment; the worker does it once a lease has run out
/// (<see cref="HandleRunOutAsync"/>). Taking a lease early is safe in the spec's terms, and
/// waiting for it to run out keeps two workers from calling the provider at once (0012 D1),
/// since a worker calls only while its lease outlasts the call (<see cref="SendMessage"/>).
/// </summary>
internal sealed class ExpireLease(MessagingDbContext db, TimeProvider time, MessagingOptions options)
{
    /// <summary>Takes back every lease that has run out. Returns how many.</summary>
    public Task<int> HandleRunOutAsync(CancellationToken cancellationToken)
    {
        var now = time.GetUtcNow();
        return TakeBackAsync(db.Messages.Where(m => m.Status == MessageStatus.InFlight && m.LeaseUntil <= now), now, cancellationToken);
    }

    /// <summary>Takes back message <paramref name="messageId"/>'s lease, run out or not. The trace
    /// replay uses this: the spec chooses when a lease is lost.</summary>
    /// <returns>False if the message wasn't in flight.</returns>
    public async Task<bool> HandleAsync(long messageId, CancellationToken cancellationToken) =>
        await TakeBackAsync(db.Messages.Where(m => m.Id == messageId && m.Status == MessageStatus.InFlight),
            time.GetUtcNow(), cancellationToken).ConfigureAwait(false) == 1;

    private Task<int> TakeBackAsync(IQueryable<Message> inFlight, DateTimeOffset now, CancellationToken cancellationToken)
    {
        var max = options.MaxAttempts;
        return inFlight.ExecuteUpdateAsync(set => set
            .SetProperty(m => m.Status, m => m.Attempts >= max ? MessageStatus.Failed : MessageStatus.Pending)
            .SetProperty(m => m.LeaseToken, (long?)null)
            .SetProperty(m => m.LeaseUntil, (DateTimeOffset?)null)
            .SetProperty(m => m.NotBefore, now)
            .SetProperty(m => m.LastError, "The worker's lease ran out before it recorded an answer."),
            cancellationToken);
    }
}
