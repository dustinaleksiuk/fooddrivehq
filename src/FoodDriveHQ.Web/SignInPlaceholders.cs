using FoodDriveHQ.SignIn;

namespace FoodDriveHQ.Web;

// Stand-in until sign-in's web edge (PLAN.md, sign-in chain step 4b) brings platform admins
// from configuration. Nothing calls the sign-in operations yet; with nobody invited, no code
// email is ever queued.

/// <summary>Nobody is invited yet, so nobody can sign in.</summary>
internal sealed class NobodyInvitedYet : IInvitedEmails
{
    public Task<bool> IsInvitedAsync(string email, CancellationToken cancellationToken) => Task.FromResult(false);
}
