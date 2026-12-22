using System.Globalization;
using FoodDriveHQ.FoodDrives.Data;
using Microsoft.EntityFrameworkCore;

namespace FoodDriveHQ.FoodDrives;

/// <summary>Emails are compared trimmed and in lower case, like sign-in's (0017 D6).</summary>
internal static class Emails
{
    public static string Normalize(string email)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(email);
        return email.Trim().ToLowerInvariant();
    }
}

/// <summary>
/// Locks held until the transaction ends, so requests whose rules look at the same rows run one
/// after the other. Without them two admins could each remove the other and leave none, or two
/// food drives could invite the same new person at once. Always taken in this order: the food
/// drive or the platform admins, then the person.
/// </summary>
internal static class Locks
{
    public static Task LockFoodDriveAsync(this FoodDrivesDbContext db, long foodDriveId, CancellationToken cancellationToken) =>
        db.LockAsync("fooddrives:food-drive:" + foodDriveId.ToString(CultureInfo.InvariantCulture), cancellationToken);

    public static Task LockPlatformAdminsAsync(this FoodDrivesDbContext db, CancellationToken cancellationToken) =>
        db.LockAsync("fooddrives:platform-admins", cancellationToken);

    public static Task LockPersonAsync(this FoodDrivesDbContext db, string email, CancellationToken cancellationToken) =>
        db.LockAsync("fooddrives:person:" + email, cancellationToken);

    private static Task<int> LockAsync(this FoodDrivesDbContext db, string key, CancellationToken cancellationToken) =>
        db.Database.ExecuteSqlAsync($"SELECT pg_advisory_xact_lock(hashtextextended({key}, 0))", cancellationToken);
}

/// <summary>Questions about people that several operations ask.</summary>
internal static class People
{
    public static Task<User?> FindPersonAsync(this FoodDrivesDbContext db, string email, CancellationToken cancellationToken) =>
        db.Users.SingleOrDefaultAsync(u => u.Email == email, cancellationToken);

    /// <summary>Only a row in <c>platform_admins</c> says so, never an empty food drive (0024 D2).</summary>
    public static Task<bool> IsPlatformAdminAsync(this FoodDrivesDbContext db, long userId, CancellationToken cancellationToken) =>
        db.PlatformAdmins.AnyAsync(a => a.UserId == userId, cancellationToken);

    /// <summary>0010 D8: is <paramref name="userId"/> the only food drive admin there?</summary>
    public static async Task<bool> IsOnlyAdminAsync(
        this FoodDrivesDbContext db, long userId, long foodDriveId, CancellationToken cancellationToken)
    {
        var admins = await db.Assignments
            .Where(a => a.FoodDriveId == foodDriveId && a.Role == FoodDriveRole.FoodDriveAdmin)
            .Select(a => a.UserId).Take(2).ToListAsync(cancellationToken).ConfigureAwait(false);
        return admins is [var only] && only == userId;
    }

    /// <summary>
    /// After someone's last role in their food drive is gone: a platform admin stays, in no food
    /// drive; anyone else is deleted, and can be invited elsewhere (0024 D3).
    /// </summary>
    public static async Task LeaveFoodDriveAsync(this FoodDrivesDbContext db, User person, CancellationToken cancellationToken)
    {
        if (await db.IsPlatformAdminAsync(person.Id, cancellationToken).ConfigureAwait(false))
        {
            person.FoodDriveId = null;
        }
        else
        {
            db.Users.Remove(person);
        }
    }
}
