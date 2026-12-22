using FoodDriveHQ.FoodDrives.Data;
using Microsoft.EntityFrameworkCore;

namespace FoodDriveHQ.FoodDrives.Operations;

/// <summary>
/// May this proven email sign in? Only if it holds a role. Spec: <c>signIn</c> (access.qnt;
/// 0014 D7); named for what it does, since signing in is the sign-in module's. It joins the
/// caller's transaction on the request's shared connection (0016 D2).
/// </summary>
public sealed class CheckInvited
{
    private readonly FoodDrivesDbContext db;

    internal CheckInvited(FoodDrivesDbContext db) => this.db = db;

    public async Task<Outcome> HandleAsync(string email, CancellationToken cancellationToken)
    {
        email = Emails.Normalize(email);

        // Someone in a food drive holds a role there; anyone else must be a platform admin.
        var invited = await db.Users.AnyAsync(
            u => u.Email == email && (u.FoodDriveId != null || db.PlatformAdmins.Any(a => a.UserId == u.Id)),
            cancellationToken).ConfigureAwait(false);
        return invited ? Outcome.Ok() : Outcome.Refused(RefusalReason.NotInvited);
    }
}
