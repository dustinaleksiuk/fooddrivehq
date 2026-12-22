using FoodDriveHQ.FoodDrives.Data;
using Microsoft.EntityFrameworkCore;

namespace FoodDriveHQ.FoodDrives.Operations;

/// <summary>Every food drive, for platform admins. Spec: <c>ViewFoodDrives</c> (access.qnt; 0025).</summary>
public sealed class ViewFoodDrives
{
    private readonly FoodDrivesDbContext db;
    private readonly Requests requests;

    internal ViewFoodDrives(FoodDrivesDbContext db, Requests requests)
    {
        this.db = db;
        this.requests = requests;
    }

    /// <returns>The food drives by name, or why it was refused.</returns>
    public Task<Outcome<IReadOnlyList<FoodDriveSummary>>> HandleAsync(string actorEmail, CancellationToken cancellationToken) =>
        requests.ReadPlatformAsync<IReadOnlyList<FoodDriveSummary>>(actorEmail, async () =>
            await db.FoodDrives.OrderBy(d => d.Name).ThenBy(d => d.Id)
                .Select(d => new FoodDriveSummary(d.Name, d.Slug))
                .ToListAsync(cancellationToken).ConfigureAwait(false), cancellationToken);
}

/// <param name="Name">What people call it.</param>
/// <param name="Slug">Its name in the URL.</param>
public sealed record FoodDriveSummary(string Name, string Slug);
