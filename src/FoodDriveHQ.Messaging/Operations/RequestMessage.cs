using FoodDriveHQ.Messaging.Data;
using Microsoft.EntityFrameworkCore;

namespace FoodDriveHQ.Messaging.Operations;

/// <summary>
/// A module writes a message to the outbox. Spec: <c>request</c> (messaging.qnt; 0007 D4, 0012).
/// It joins the caller's transaction on the request's shared connection (0016 D2, D3): if the
/// caller rolls back, nothing is queued. Called with no transaction open, the insert stands alone.
/// </summary>
public sealed class RequestMessage
{
    private readonly MessagingDbContext db;
    private readonly TimeProvider time;

    internal RequestMessage(MessagingDbContext db, TimeProvider time)
    {
        this.db = db;
        this.time = time;
    }

    /// <param name="email">What to send, and to whom.</param>
    /// <param name="expiresAt">Nothing is sent at or after this moment (0012 D2); null if it never
    /// expires. Must be in the future.</param>
    /// <returns>The message's id in the outbox.</returns>
    public async Task<long> HandleAsync(OutgoingEmail email, DateTimeOffset? expiresAt, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(email);
        ArgumentException.ThrowIfNullOrWhiteSpace(email.To);
        var now = time.GetUtcNow();
        // The spec's guard: a message can't be requested already expired.
        if (expiresAt <= now)
        {
            throw new ArgumentOutOfRangeException(nameof(expiresAt), expiresAt, "A message can't be requested already expired.");
        }

        var message = new Message
        {
            Kind = email.Kind,
            ToAddress = email.To,
            Subject = email.Subject,
            Body = email.Body,
            HtmlBody = email.HtmlBody,
            RequestedAt = now,
            ExpiresAt = expiresAt,
            Status = MessageStatus.Pending,
            Attempts = 0,
            NotBefore = now,
        };
        db.Messages.Add(message);

        // EF Core would otherwise start a transaction of its own, which Postgres refuses inside
        // the caller's. One insert needs none: it runs in the caller's transaction if there is one.
        db.Database.AutoTransactionBehavior = AutoTransactionBehavior.Never;
        await db.SaveChangesAsync(cancellationToken).ConfigureAwait(false);
        return message.Id;
    }
}
