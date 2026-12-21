using FoodDriveHQ.Messaging.Data;
using FoodDriveHQ.Messaging.Delivery;
using Microsoft.EntityFrameworkCore;

namespace FoodDriveHQ.Messaging.Operations;

/// <summary>What a worker holds after a claim: its lease on one message. Lost if the worker crashes.</summary>
/// <param name="MessageId">The outbox row.</param>
/// <param name="Token">The lease token; the row keeps it while this lease holds.</param>
/// <param name="Attempt">Attempts used, this one included.</param>
/// <param name="Email">What to send.</param>
internal sealed record Lease(long MessageId, long Token, int Attempt, EmailToSend Email);

/// <summary>
/// A worker claims a pending message with a fresh lease token, using up one attempt. Spec:
/// <c>claim</c> (messaging.qnt; 0012). <c>SELECT ... FOR UPDATE SKIP LOCKED</c>, so two workers
/// never claim the same message, and neither waits for the other.
/// </summary>
internal sealed class ClaimMessage(MessagingDbContext db, TimeProvider time, MessagingOptions options)
{
    /// <summary>Claims the oldest message that is ready. Null when there is none.</summary>
    public Task<Lease?> HandleAsync(CancellationToken cancellationToken) => ClaimAsync(onlyId: null, cancellationToken);

    /// <summary>Claims message <paramref name="messageId"/> if it is ready. The trace replay uses
    /// this, because the spec chooses which message a worker claims.</summary>
    public Task<Lease?> HandleAsync(long messageId, CancellationToken cancellationToken) => ClaimAsync(messageId, cancellationToken);

    private async Task<Lease?> ClaimAsync(long? onlyId, CancellationToken cancellationToken)
    {
        var now = time.GetUtcNow();
        var transaction = await db.Database.BeginTransactionAsync(cancellationToken).ConfigureAwait(false);
        await using (transaction.ConfigureAwait(false))
        {
            // The spec's guard: pending, not expired, attempts left. Not in the spec: the wait
            // before a retry (not_before), which only makes a worker claim later.
            var ready = onlyId is { } id
                ? db.Messages.FromSql($"""
                    SELECT * FROM messaging.messages
                    WHERE id = {id} AND status = 'Pending' AND (expires_at IS NULL OR expires_at > {now})
                      AND attempts < {options.MaxAttempts} AND not_before <= {now}
                    FOR UPDATE SKIP LOCKED
                    """)
                : db.Messages.FromSql($"""
                    SELECT * FROM messaging.messages
                    WHERE status = 'Pending' AND (expires_at IS NULL OR expires_at > {now})
                      AND attempts < {options.MaxAttempts} AND not_before <= {now}
                    ORDER BY id
                    LIMIT 1
                    FOR UPDATE SKIP LOCKED
                    """);

            // Not composed further: Postgres won't take FOR UPDATE inside the subquery EF Core would wrap it in.
            var message = (await ready.ToListAsync(cancellationToken).ConfigureAwait(false)).SingleOrDefault();
            if (message is null)
            {
                return null;
            }

            var token = await db.Database
                .SqlQuery<long>($"SELECT nextval('messaging.lease_tokens') AS \"Value\"")
                .SingleAsync(cancellationToken).ConfigureAwait(false);

            message.Status = MessageStatus.InFlight;
            message.LeaseToken = token;
            message.LeaseUntil = now + options.LeaseDuration;
            message.Attempts += 1;

            await db.SaveChangesAsync(cancellationToken).ConfigureAwait(false);
            await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);

            return new Lease(message.Id, token, message.Attempts,
                new EmailToSend(message.Id, message.ToAddress, message.Subject, message.Body, message.HtmlBody));
        }
    }
}
