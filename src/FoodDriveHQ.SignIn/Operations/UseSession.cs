using FoodDriveHQ.SignIn.Data;
using Microsoft.EntityFrameworkCore;

namespace FoodDriveHQ.SignIn.Operations;

/// <summary>
/// A request arrives with a session cookie. Spec: <c>useSession</c> (signin.qnt; 0017 D7).
/// A live session is renewed and says who the person is; anything else is refused.
/// </summary>
public sealed class UseSession
{
    private readonly SignInDbContext db;
    private readonly TimeProvider time;
    private readonly SignInOptions options;

    internal UseSession(SignInDbContext db, TimeProvider time, SignInOptions options)
    {
        this.db = db;
        this.time = time;
        this.options = options;
    }

    /// <param name="token">The token from the cookie.</param>
    public async Task<Outcome<SessionUser>> HandleAsync(string token, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(token);
        var hash = SessionTokens.Hash(token);
        var now = time.GetUtcNow();

        var transaction = await db.Database.BeginTransactionAsync(cancellationToken).ConfigureAwait(false);
        await using (transaction.ConfigureAwait(false))
        {
            var session = await db.Sessions.SingleOrDefaultAsync(s => s.TokenHash == hash, cancellationToken).ConfigureAwait(false);

            // Spec sessionLive: exists, not signed out, and now < lastUsed + SESSION_IDLE.
            if (session is null || session.EndedAt is not null || now >= session.LastUsedAt + options.SessionIdleTimeout)
            {
                return Outcomes.Refused<SessionUser>(RefusalReason.SessionInvalid);
            }

            // D7: each use renews the session.
            session.LastUsedAt = now;
            await db.SaveChangesAsync(cancellationToken).ConfigureAwait(false);
            await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
            return Outcomes.Ok(new SessionUser(session.Email));
        }
    }
}
