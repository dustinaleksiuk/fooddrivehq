using FoodDriveHQ.Messaging.Data;
using Microsoft.EntityFrameworkCore;

namespace FoodDriveHQ.Messaging.Operations;

/// <summary>
/// A pending message past its expiry is marked expired (0012 D2). Spec: <c>markExpired</c>
/// (messaging.qnt). The worker sweeps them all; the trace replay marks one.
/// </summary>
internal sealed class MarkExpired(MessagingDbContext db, TimeProvider time)
{
    /// <summary>Marks every pending message that has expired. Returns how many.</summary>
    public Task<int> HandleAllAsync(CancellationToken cancellationToken) =>
        MarkAsync(db.Messages, cancellationToken);

    /// <summary>Marks message <paramref name="messageId"/> if it is pending and has expired.</summary>
    /// <returns>False if it wasn't.</returns>
    public async Task<bool> HandleAsync(long messageId, CancellationToken cancellationToken) =>
        await MarkAsync(db.Messages.Where(m => m.Id == messageId), cancellationToken).ConfigureAwait(false) == 1;

    private Task<int> MarkAsync(IQueryable<Message> messages, CancellationToken cancellationToken)
    {
        var now = time.GetUtcNow();
        return messages
            .Where(m => m.Status == MessageStatus.Pending && m.ExpiresAt != null && m.ExpiresAt <= now)
            .ExecuteUpdateAsync(set => set.SetProperty(m => m.Status, MessageStatus.Expired), cancellationToken);
    }
}
