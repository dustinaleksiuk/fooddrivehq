using FoodDriveHQ.SignIn.Data;

namespace FoodDriveHQ.SignIn.Operations;

/// <summary>
/// Google or Microsoft has signed someone in. Spec: <c>providerSignIn</c> (signin.qnt; 0017 D6).
/// The web side (redirects, app registrations) comes later; this is the rule it will call.
/// Which provider it was changes nothing here, so it isn't a parameter.
/// </summary>
public sealed class ProviderSignIn
{
    private readonly SignInDbContext db;
    private readonly IInvitedEmails invited;
    private readonly TimeProvider time;

    internal ProviderSignIn(SignInDbContext db, IInvitedEmails invited, TimeProvider time)
    {
        this.db = db;
        this.invited = invited;
        this.time = time;
    }

    /// <param name="email">The email the provider gave; normalized here.</param>
    /// <param name="emailVerified">Whether the provider vouches for it (Google's <c>email_verified</c>;
    /// for Microsoft, see 0017 D6). Anyone refused is told to use the emailed code.</param>
    public async Task<Outcome<NewSession>> HandleAsync(string email, bool emailVerified, CancellationToken cancellationToken)
    {
        email = Emails.Normalize(email);
        if (!emailVerified)
        {
            return Outcomes.Refused<NewSession>(RefusalReason.EmailNotVerified);
        }

        var transaction = await db.Database.BeginTransactionAsync(cancellationToken).ConfigureAwait(false);
        await using (transaction.ConfigureAwait(false))
        {
            if (!await invited.IsInvitedAsync(email, cancellationToken).ConfigureAwait(false))
            {
                return Outcomes.Refused<NewSession>(RefusalReason.NotInvited);
            }

            db.Sessions.Add(SessionTokens.Create(email, time.GetUtcNow(), out var token));
            await db.SaveChangesAsync(cancellationToken).ConfigureAwait(false);
            await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
            return Outcomes.Ok(new NewSession(token));
        }
    }
}
