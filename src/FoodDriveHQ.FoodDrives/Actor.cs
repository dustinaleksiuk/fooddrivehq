using FoodDriveHQ.FoodDrives.Data;
using Microsoft.EntityFrameworkCore;

namespace FoodDriveHQ.FoodDrives;

/// <summary>
/// The person asking, with their roles in the food drive the request names, and the permission
/// rule: the spec's <c>allowed</c> (0005 D1-D4). Roles are read on every request (0014 D7).
/// </summary>
internal sealed record Actor(string Email, bool IsPlatformAdmin, IReadOnlyList<Actor.Held> Roles)
{
    internal sealed record Held(FoodDriveRole Role, bool? StaffActive);

    /// <summary>Spec <c>governs</c> on a food drive: a platform admin, or its admin. Coordinators,
    /// who govern less, come with regions and areas.</summary>
    public bool Governs => IsPlatformAdmin || Has(FoodDriveRole.FoodDriveAdmin);

    /// <summary>0010 D7: stats at any level you govern; viewers see them all.</summary>
    public bool MayViewStats => Governs || Has(FoodDriveRole.FoodDriveViewer);

    /// <summary>0025: people at any level you govern; viewers and staff see nobody.</summary>
    public bool MayViewPeople => Governs;

    /// <summary>Whoever governs, and staff who are switched on (0005 D12).</summary>
    public bool MayUseCallCentre => Governs || Roles.Any(r => r is { Role: FoodDriveRole.Staff, StaffActive: true });

    private bool Has(FoodDriveRole role) => Roles.Any(r => r.Role == role);

    /// <param name="db">The module's tables.</param>
    /// <param name="email">Normalized.</param>
    /// <param name="foodDriveId">The food drive asked about, already set for the transaction;
    /// null for a request about the platform, or a food drive that doesn't exist.</param>
    public static async Task<Actor> LoadAsync(
        FoodDrivesDbContext db, string email, long? foodDriveId, CancellationToken cancellationToken)
    {
        var user = await db.Users.AsNoTracking()
            .Where(u => u.Email == email)
            .Select(u => new { u.Id, IsPlatformAdmin = db.PlatformAdmins.Any(a => a.UserId == u.Id) })
            .SingleOrDefaultAsync(cancellationToken).ConfigureAwait(false);
        if (user is null || foodDriveId is null)
        {
            return new Actor(email, user?.IsPlatformAdmin ?? false, []);
        }

        var roles = await db.Assignments
            .Where(a => a.UserId == user.Id && a.FoodDriveId == foodDriveId)
            .Select(a => new Held(a.Role, a.StaffActive))
            .ToListAsync(cancellationToken).ConfigureAwait(false);
        return new Actor(email, user.IsPlatformAdmin, roles);
    }
}
