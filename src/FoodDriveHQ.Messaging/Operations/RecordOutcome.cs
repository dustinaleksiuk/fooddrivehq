using FoodDriveHQ.Messaging.Data;
using FoodDriveHQ.Messaging.Delivery;
using Microsoft.EntityFrameworkCore;

namespace FoodDriveHQ.Messaging.Operations;

/// <summary>
/// The worker records the provider's answer, only if it still holds the lease. Spec:
/// <c>record</c> (messaging.qnt; 0012). One conditional update on the lease token: if another
/// worker has taken over, nothing changes.
/// </summary>
internal sealed class RecordOutcome(MessagingDbContext db, TimeProvider time, MessagingOptions options)
{
    /// <returns>True if recorded; false if the lease was lost (spec: <c>recordLostLease</c>).</returns>
    public async Task<bool> HandleAsync(Lease lease, SendResult result, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(lease);
        ArgumentNullException.ThrowIfNull(result);
        var now = time.GetUtcNow();

        // Spec: Delivered => Sent; Permanent => Failed; Transient (or a lost answer) => retry, or
        // Failed after the last attempt. The lease holds, so attempts is still lease.Attempt.
        var status = result.Answer switch
        {
            SendAnswer.Delivered => MessageStatus.Sent,
            SendAnswer.Permanent => MessageStatus.Failed,
            _ => lease.Attempt >= options.MaxAttempts ? MessageStatus.Failed : MessageStatus.Pending,
        };
        var error = result.Answer == SendAnswer.Delivered ? null : Shorten(result.Error ?? result.Answer.ToString());
        var notBefore = now + (options.RetryDelay * lease.Attempt);

        var updated = await db.Messages
            .Where(m => m.Id == lease.MessageId && m.Status == MessageStatus.InFlight && m.LeaseToken == lease.Token)
            .ExecuteUpdateAsync(set => set
                .SetProperty(m => m.Status, status)
                .SetProperty(m => m.LeaseToken, (long?)null)
                .SetProperty(m => m.LeaseUntil, (DateTimeOffset?)null)
                .SetProperty(m => m.NotBefore, notBefore)
                .SetProperty(m => m.LastError, error),
                cancellationToken).ConfigureAwait(false);
        return updated == 1;
    }

    internal static string Shorten(string error) => error.Length <= 1000 ? error : error[..1000];
}
