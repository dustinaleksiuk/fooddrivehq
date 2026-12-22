using FoodDriveHQ.FoodDrives.Data;
using Microsoft.EntityFrameworkCore;

namespace FoodDriveHQ.FoodDrives.Operations;

/// <summary>
/// A platform admin creates a food drive, in Off-season. Spec: <c>CreateFoodDrive</c>
/// (access.qnt; 0017 D9, 0024 D4).
/// </summary>
public sealed class CreateFoodDrive
{
    private readonly FoodDrivesDbContext db;
    private readonly Requests requests;

    internal CreateFoodDrive(FoodDrivesDbContext db, Requests requests)
    {
        this.db = db;
        this.requests = requests;
    }

    /// <param name="actorEmail">Who asks.</param>
    /// <param name="name">What people call it; trimmed here.</param>
    /// <param name="slug">Its name in the URL, for good.</param>
    public Task<Outcome> HandleAsync(string actorEmail, string name, Slug slug, CancellationToken cancellationToken)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(name);
        ArgumentNullException.ThrowIfNull(slug);
        name = name.Trim();

        return requests.OnPlatformAsync(actorEmail, async () =>
        {
            // The unique index decides, also between two requests at the same moment.
            var phase = nameof(Phase.OffSeason);
            var added = await db.Database.ExecuteSqlAsync(
                $"INSERT INTO fooddrives.food_drives (name, slug, phase) VALUES ({name}, {slug.Value}, {phase}) ON CONFLICT (slug) DO NOTHING",
                cancellationToken).ConfigureAwait(false);
            return added == 1 ? null : RefusalReason.SlugTaken;
        }, cancellationToken);
    }
}
