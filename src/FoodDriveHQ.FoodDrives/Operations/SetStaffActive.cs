using FoodDriveHQ.FoodDrives.Data;
using Microsoft.EntityFrameworkCore;

namespace FoodDriveHQ.FoodDrives.Operations;

/// <summary>Switches a call-centre person off, or on again, without taking their role away.
/// Spec: <c>SetStaffActive</c> (access.qnt; 0005 D12).</summary>
public sealed class SetStaffActive
{
    private readonly FoodDrivesDbContext db;
    private readonly Requests requests;

    internal SetStaffActive(FoodDrivesDbContext db, Requests requests)
    {
        this.db = db;
        this.requests = requests;
    }

    public Task<Outcome> HandleAsync(
        string actorEmail, Slug foodDrive, string personEmail, bool active, CancellationToken cancellationToken)
    {
        personEmail = Emails.Normalize(personEmail);
        return requests.ChangeAsync(actorEmail, foodDrive, actor => actor.Governs, async (_, drive) =>
        {
            var staff = await db.Assignments.SingleOrDefaultAsync(
                a => a.FoodDriveId == drive.Id && a.Role == FoodDriveRole.Staff
                    && db.Users.Any(u => u.Id == a.UserId && u.Email == personEmail),
                cancellationToken).ConfigureAwait(false);
            if (staff is null)
            {
                return RefusalReason.NotFound;
            }

            staff.StaffActive = active;
            return null;
        }, cancellationToken);
    }
}
