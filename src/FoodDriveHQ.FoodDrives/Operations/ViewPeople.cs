using FoodDriveHQ.FoodDrives.Data;
using Microsoft.EntityFrameworkCore;

namespace FoodDriveHQ.FoodDrives.Operations;

/// <summary>
/// Who has a role in a food drive. Spec: <c>ViewPeople</c> on a food drive (access.qnt; 0025).
/// Seeing a region's or an area's people comes with regions and areas (0024 D9).
/// </summary>
public sealed class ViewPeople
{
    private readonly FoodDrivesDbContext db;
    private readonly Requests requests;

    internal ViewPeople(FoodDrivesDbContext db, Requests requests)
    {
        this.db = db;
        this.requests = requests;
    }

    /// <returns>The people by email, or why it was refused.</returns>
    public Task<Outcome<FoodDrivePeople>> HandleAsync(string actorEmail, Slug foodDrive, CancellationToken cancellationToken) =>
        requests.ReadAsync(actorEmail, foodDrive, actor => actor.MayViewPeople, async drive =>
        {
            var roles = await db.Assignments
                .Where(a => a.FoodDriveId == drive.Id)
                .Join(db.Users, a => a.UserId, u => u.Id, (a, u) => new { u.Id, u.Email, a.Role, a.StaffActive })
                .ToListAsync(cancellationToken).ConfigureAwait(false);
            return new FoodDrivePeople(
                drive.Name,
                [.. roles.GroupBy(r => (r.Id, r.Email))
                    .OrderBy(g => g.Key.Email, StringComparer.Ordinal)
                    .Select(g => new Person(
                        g.Key.Id, g.Key.Email, [.. g.OrderBy(r => r.Role).Select(r => new HeldRole(r.Role, r.StaffActive))]))]);
        }, cancellationToken);
}

/// <summary>A food drive's people.</summary>
/// <param name="FoodDriveName">What people call the food drive.</param>
/// <param name="People">Everyone with a role in it.</param>
public sealed record FoodDrivePeople(string FoodDriveName, IReadOnlyList<Person> People);

/// <param name="Id">Names the person in a URL, where an email doesn't belong.</param>
/// <param name="Email">Normalized.</param>
/// <param name="Roles">Their roles in this food drive; at least one. Being a platform admin isn't shown.</param>
public sealed record Person(long Id, string Email, IReadOnlyList<HeldRole> Roles);
