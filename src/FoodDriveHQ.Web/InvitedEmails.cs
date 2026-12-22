using FoodDriveHQ.FoodDrives.Operations;
using FoodDriveHQ.SignIn;

namespace FoodDriveHQ.Web;

/// <summary>
/// Answers sign-in's question "is this email invited?" with the FoodDrives module's: does it hold
/// a role (0014 D7)? In the sign-in request's transaction, on the shared connection (0016 D2).
/// </summary>
internal sealed class InvitedEmails(CheckInvited checkInvited) : IInvitedEmails
{
    public async Task<bool> IsInvitedAsync(string email, CancellationToken cancellationToken) =>
        (await checkInvited.HandleAsync(email, cancellationToken).ConfigureAwait(false)).IsOk;
}
