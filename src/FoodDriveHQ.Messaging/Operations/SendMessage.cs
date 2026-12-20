using FoodDriveHQ.Messaging.Data;
using FoodDriveHQ.Messaging.Delivery;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging;

namespace FoodDriveHQ.Messaging.Operations;

/// <summary>
/// The worker checks it still holds the lease and the message hasn't expired, then calls the
/// provider. Spec: <c>send</c> (messaging.qnt; 0012).
///
/// The spec makes the check and the call one step. Here they are two, so the check looks ahead
/// by the call's timeout: the lease must not run out, and the message must not expire, before
/// the call has to be over (0012's implementation rule). No transaction is held during the call.
/// </summary>
internal sealed class SendMessage(
    MessagingDbContext db, IEmailSender sender, TimeProvider time, MessagingOptions options, ILogger<SendMessage> logger)
{
    /// <returns>The provider's answer, or null if the lease is gone or the message has expired
    /// (the provider wasn't called; the worker drops the lease).</returns>
    public async Task<SendResult?> HandleAsync(Lease lease, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(lease);
        var callEnds = time.GetUtcNow() + options.SendTimeout;

        var stillHeld = await db.Messages.AnyAsync(
            m => m.Id == lease.MessageId && m.Status == MessageStatus.InFlight && m.LeaseToken == lease.Token
                && m.LeaseUntil > callEnds && (m.ExpiresAt == null || m.ExpiresAt > callEnds),
            cancellationToken).ConfigureAwait(false);
        if (!stillHeld)
        {
            return null;
        }

        using var timeout = new CancellationTokenSource(options.SendTimeout, time);
        using var linked = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken, timeout.Token);
        try
        {
            return await sender.SendAsync(lease.Email, linked.Token).ConfigureAwait(false);
        }
        catch (Exception e) when (!cancellationToken.IsCancellationRequested)
        {
            // No answer: the provider may or may not have sent it (spec: LostAnswer). Retry.
            Log.NoAnswer(logger, e, lease.MessageId, lease.Attempt);
            var what = e is OperationCanceledException ? $"No answer within {options.SendTimeout}" : e.Message;
            return new SendResult(SendAnswer.Transient, what);
        }
    }
}
