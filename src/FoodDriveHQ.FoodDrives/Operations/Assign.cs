using FoodDriveHQ.FoodDrives.Data;
using Microsoft.EntityFrameworkCore;

namespace FoodDriveHQ.FoodDrives.Operations;

/// <summary>
/// Gives someone a role; for a new email this is also the invite (0005 D5). Spec: <c>Assign</c>
/// (access.qnt; 0005 D3). One method per kind of role, so a role can't be paired with the wrong
/// kind of scope.
/// </summary>
public sealed class Assign
{
    private readonly FoodDrivesDbContext db;
    private readonly Requests requests;

    internal Assign(FoodDrivesDbContext db, Requests requests)
    {
        this.db = db;
        this.requests = requests;
    }

    /// <summary>Gives <paramref name="personEmail"/> a role on the food drive.</summary>
    public Task<Outcome> HandleAsync(
        string actorEmail, Slug foodDrive, string personEmail, FoodDriveRole role, CancellationToken cancellationToken)
    {
        personEmail = Emails.Normalize(personEmail);
        return requests.ChangeAsync(actorEmail, foodDrive, actor => actor.Governs, async (_, drive) =>
        {
            await db.LockPersonAsync(personEmail, cancellationToken).ConfigureAwait(false);
            var person = await db.FindPersonAsync(personEmail, cancellationToken).ConfigureAwait(false);

            // A person works within one food drive (0001).
            if (person?.FoodDriveId is { } current && current != drive.Id)
            {
                return RefusalReason.OtherFoodDrive;
            }

            if (person is null)
            {
                person = new User { Email = personEmail };
                db.Users.Add(person);
            }

            // Saved first: the assignment's foreign key needs the person in this food drive.
            person.FoodDriveId = drive.Id;
            await db.SaveChangesAsync(cancellationToken).ConfigureAwait(false);

            if (!await db.Assignments.AnyAsync(
                a => a.UserId == person.Id && a.FoodDriveId == drive.Id && a.Role == role, cancellationToken).ConfigureAwait(false))
            {
                db.Assignments.Add(new Assignment
                {
                    UserId = person.Id,
                    FoodDriveId = drive.Id,
                    Role = role,
                    StaffActive = role == FoodDriveRole.Staff ? true : null,
                });
            }

            return null;
        }, cancellationToken);
    }

    /// <summary>Makes <paramref name="personEmail"/> a platform admin.</summary>
    public Task<Outcome> HandlePlatformAdminAsync(string actorEmail, string personEmail, CancellationToken cancellationToken)
    {
        personEmail = Emails.Normalize(personEmail);
        return requests.OnPlatformAsync(actorEmail, async () =>
        {
            await db.LockPersonAsync(personEmail, cancellationToken).ConfigureAwait(false);
            var person = await db.FindPersonAsync(personEmail, cancellationToken).ConfigureAwait(false);
            if (person is null)
            {
                person = new User { Email = personEmail };
                db.Users.Add(person);
                await db.SaveChangesAsync(cancellationToken).ConfigureAwait(false);
            }

            if (!await db.IsPlatformAdminAsync(person.Id, cancellationToken).ConfigureAwait(false))
            {
                db.PlatformAdmins.Add(new PlatformAdmin { UserId = person.Id });
            }

            return null;
        }, cancellationToken);
    }
}
