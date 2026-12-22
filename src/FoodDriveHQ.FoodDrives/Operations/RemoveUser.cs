using FoodDriveHQ.FoodDrives.Data;
using Microsoft.EntityFrameworkCore;

namespace FoodDriveHQ.FoodDrives.Operations;

/// <summary>
/// Removes a person from a food drive: all their roles there. Spec: <c>RemoveUser</c>
/// (access.qnt; 0024 D3). A platform admin stays one; anyone else is deleted and can be invited
/// elsewhere. Someone who has no role there: Ok, nothing changes.
/// </summary>
public sealed class RemoveUser
{
    private readonly FoodDrivesDbContext db;
    private readonly Requests requests;

    internal RemoveUser(FoodDrivesDbContext db, Requests requests)
    {
        this.db = db;
        this.requests = requests;
    }

    // It takes the right to remove each of their roles there. Every role so far needs the whole
    // food drive's; coordinators' roles will need less (0024 D3).
    public Task<Outcome> HandleAsync(string actorEmail, Slug foodDrive, string personEmail, CancellationToken cancellationToken)
    {
        personEmail = Emails.Normalize(personEmail);
        return requests.ChangeAsync(actorEmail, foodDrive, actor => actor.Governs, async (actor, drive) =>
        {
            await db.LockPersonAsync(personEmail, cancellationToken).ConfigureAwait(false);
            var person = await db.FindPersonAsync(personEmail, cancellationToken).ConfigureAwait(false);
            if (person?.FoodDriveId != drive.Id)
            {
                return null;
            }

            if (personEmail == actor.Email && !actor.IsPlatformAdmin
                && await db.IsOnlyAdminAsync(person.Id, drive.Id, cancellationToken).ConfigureAwait(false))
            {
                return RefusalReason.LastFoodDriveAdmin;
            }

            // Deleted at once, before the person leaves the food drive (foreign key).
            await db.Assignments.Where(a => a.UserId == person.Id && a.FoodDriveId == drive.Id)
                .ExecuteDeleteAsync(cancellationToken).ConfigureAwait(false);
            await db.LeaveFoodDriveAsync(person, cancellationToken).ConfigureAwait(false);
            return null;
        }, cancellationToken);
    }
}
