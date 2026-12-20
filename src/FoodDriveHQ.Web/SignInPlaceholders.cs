using FoodDriveHQ.SignIn;

namespace FoodDriveHQ.Web;

// Stand-ins until sign-in's web edge (PLAN.md, sign-in chain step 4) brings platform admins
// from configuration and the code email through the outbox. Nothing calls the sign-in
// operations yet; with nobody invited, no code email is ever queued.

/// <summary>Nobody is invited yet, so nobody can sign in.</summary>
internal sealed class NobodyInvitedYet : IInvitedEmails
{
    public Task<bool> IsInvitedAsync(string email, CancellationToken cancellationToken) => Task.FromResult(false);
}

/// <summary>Code emails aren't sent yet. Unreachable while nobody is invited.</summary>
internal sealed class NoCodeEmailsYet : ISignInCodeOutbox
{
    public Task EnqueueAsync(SignInCodeEmail email, CancellationToken cancellationToken) =>
        throw new InvalidOperationException("Sign-in code emails arrive with sign-in's web edge (PLAN.md, step 4).");
}
