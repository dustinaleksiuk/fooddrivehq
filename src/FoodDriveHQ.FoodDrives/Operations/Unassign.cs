using FoodDriveHQ.FoodDrives.Data;
using Microsoft.EntityFrameworkCore;

namespace FoodDriveHQ.FoodDrives.Operations;

/// <summary>
/// Takes one role away from someone, never their only one. Spec: <c>Unassign</c>
/// (access.qnt; 0010 D8, 0024 D3). Taking away a role they don't have is Ok and changes nothing.
/// </summary>
public sealed class Unassign
{
    private readonly FoodDrivesDbContext db;
    private readonly Requests requests;

    internal Unassign(FoodDrivesDbContext db, Requests requests)
    {
        this.db = db;
        this.requests = requests;
    }

    /// <summary>Takes away a role on the food drive.</summary>
    public Task<Outcome> HandleAsync(
        string actorEmail, Slug foodDrive, string personEmail, FoodDriveRole role, CancellationToken cancellationToken)
    {
        personEmail = Emails.Normalize(personEmail);
        return requests.ChangeAsync(actorEmail, foodDrive, actor => actor.Governs, async (actor, drive) =>
        {
            await db.LockPersonAsync(personEmail, cancellationToken).ConfigureAwait(false);
            var person = await db.FindPersonAsync(personEmail, cancellationToken).ConfigureAwait(false);
            if (person is null)
            {
                return null;
            }

            // All their food drive roles are in one food drive, so this is every one they have.
            var held = await db.Assignments
                .Where(a => a.UserId == person.Id && a.FoodDriveId == drive.Id)
                .ToListAsync(cancellationToken).ConfigureAwait(false);
            if (held.SingleOrDefault(a => a.Role == role) is not { } assignment)
            {
                return null;
            }

            // The spec's selfLockout: checked before LastRole.
            if (role == FoodDriveRole.FoodDriveAdmin && personEmail == actor.Email && !actor.IsPlatformAdmin
                && await db.IsOnlyAdminAsync(person.Id, drive.Id, cancellationToken).ConfigureAwait(false))
            {
                return RefusalReason.LastFoodDriveAdmin;
            }

            var last = held.Count == 1;
            if (last && !await db.IsPlatformAdminAsync(person.Id, cancellationToken).ConfigureAwait(false))
            {
                return RefusalReason.LastRole;
            }

            db.Assignments.Remove(assignment);
            if (last)
            {
                // The row must be gone before the person leaves the food drive (foreign key).
                await db.SaveChangesAsync(cancellationToken).ConfigureAwait(false);
                await db.LeaveFoodDriveAsync(person, cancellationToken).ConfigureAwait(false);
            }

            return null;
        }, cancellationToken);
    }

    /// <summary>Takes away the platform admin role. Someone with no other role is deleted.</summary>
    public Task<Outcome> HandlePlatformAdminAsync(string actorEmail, string personEmail, CancellationToken cancellationToken)
    {
        personEmail = Emails.Normalize(personEmail);
        return requests.OnPlatformAsync(actorEmail, async () =>
        {
            await db.LockPersonAsync(personEmail, cancellationToken).ConfigureAwait(false);
            var person = await db.FindPersonAsync(personEmail, cancellationToken).ConfigureAwait(false);
            var admin = person is null
                ? null
                : await db.PlatformAdmins.SingleOrDefaultAsync(a => a.UserId == person.Id, cancellationToken).ConfigureAwait(false);
            if (admin is null)
            {
                return null;
            }

            if (await db.PlatformAdmins.CountAsync(cancellationToken).ConfigureAwait(false) == 1)
            {
                return RefusalReason.LastPlatformAdmin;
            }

            db.PlatformAdmins.Remove(admin);
            // In a food drive means they still hold a role there; otherwise this was their only one.
            if (person!.FoodDriveId is null)
            {
                db.Users.Remove(person);
            }

            return null;
        }, cancellationToken);
    }
}
