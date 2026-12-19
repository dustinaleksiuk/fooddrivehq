using FoodDriveHQ.SignIn.Data;
using Microsoft.EntityFrameworkCore;

namespace FoodDriveHQ.SignIn.Operations;

/// <summary>
/// Someone signs out. Spec: <c>signOut</c> (signin.qnt; 0017 D7). The session ends for good.
/// Signing out twice, or with a dead or unknown session, is Ok and changes nothing more.
/// </summary>
public sealed class SignOut
{
    private readonly SignInDbContext db;
    private readonly TimeProvider time;

    internal SignOut(SignInDbContext db, TimeProvider time)
    {
        this.db = db;
        this.time = time;
    }

    /// <param name="token">The token from the cookie.</param>
    public async Task<Outcome> HandleAsync(string token, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(token);
        var hash = SessionTokens.Hash(token);
        var now = time.GetUtcNow();

        // One statement, so it is its own transaction.
        await db.Sessions
            .Where(s => s.TokenHash == hash && s.EndedAt == null)
            .ExecuteUpdateAsync(s => s.SetProperty(x => x.EndedAt, now), cancellationToken).ConfigureAwait(false);
        return Outcome.Ok();
    }
}
