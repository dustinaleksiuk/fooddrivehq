using System.Globalization;
using FoodDriveHQ.FoodDrives.Data;
using Microsoft.EntityFrameworkCore;

namespace FoodDriveHQ.FoodDrives;

/// <summary>
/// The one way into a food drive (0024 D5). In one transaction: find the food drive by its slug,
/// set it for the transaction so row-level security shows only its rows, load the person's roles
/// there and check the permission rule, then do the work. Nothing is saved when it is refused.
/// Requests about the platform itself go the same way, without a food drive.
/// </summary>
internal sealed class Requests(FoodDrivesDbContext db)
{
    /// <summary>The work of an operation, once allowed. Returns why it is refused after all, or
    /// null when it went ahead. It must refuse before it changes anything.</summary>
    public delegate Task<RefusalReason?> Work<in T>(Actor actor, T target);

    /// <summary>A request that changes a food drive. Holds its lock, so <paramref name="work"/>
    /// can count on what it reads.</summary>
    public Task<Outcome> ChangeAsync(
        string actorEmail, Slug slug, Func<Actor, bool> allowed, Work<FoodDrive> work, CancellationToken cancellationToken) =>
        OnFoodDriveAsync(actorEmail, slug, allowed, work, changes: true, cancellationToken);

    /// <summary>A request that only reads a food drive: may this person?</summary>
    public Task<Outcome> CheckAsync(string actorEmail, Slug slug, Func<Actor, bool> allowed, CancellationToken cancellationToken) =>
        OnFoodDriveAsync(actorEmail, slug, allowed, (_, _) => Task.FromResult<RefusalReason?>(null), changes: false, cancellationToken);

    /// <summary>A request that shows something of a food drive: what <paramref name="read"/>
    /// returns. Takes no lock and saves nothing.</summary>
    public async Task<Outcome<T>> ReadAsync<T>(
        string actorEmail, Slug slug, Func<Actor, bool> allowed, Func<FoodDrive, Task<T>> read, CancellationToken cancellationToken)
        where T : class
    {
        T? value = null;
        var outcome = await OnFoodDriveAsync(actorEmail, slug, allowed, async (_, drive) =>
        {
            value = await read(drive).ConfigureAwait(false);
            return null;
        }, changes: false, cancellationToken).ConfigureAwait(false);
        return new Outcome<T>(value, outcome.Refusal);
    }

    /// <summary>A request that changes something about the platform: platform admins only. Holds
    /// the platform admins' lock.</summary>
    public Task<Outcome> OnPlatformAsync(string actorEmail, Func<Task<RefusalReason?>> work, CancellationToken cancellationToken) =>
        OnPlatformAsync(actorEmail, work, changes: true, cancellationToken);

    /// <summary>A request that shows something about the platform: platform admins only.</summary>
    public async Task<Outcome<T>> ReadPlatformAsync<T>(string actorEmail, Func<Task<T>> read, CancellationToken cancellationToken)
        where T : class
    {
        T? value = null;
        var outcome = await OnPlatformAsync(actorEmail, async () =>
        {
            value = await read().ConfigureAwait(false);
            return null;
        }, changes: false, cancellationToken).ConfigureAwait(false);
        return new Outcome<T>(value, outcome.Refusal);
    }

    private async Task<Outcome> OnPlatformAsync(
        string actorEmail, Func<Task<RefusalReason?>> work, bool changes, CancellationToken cancellationToken)
    {
        actorEmail = Emails.Normalize(actorEmail);
        db.ChangeTracker.Clear();
        var transaction = await db.Database.BeginTransactionAsync(cancellationToken).ConfigureAwait(false);
        await using (transaction.ConfigureAwait(false))
        {
            if (changes)
            {
                await db.LockPlatformAdminsAsync(cancellationToken).ConfigureAwait(false);
            }

            var actor = await Actor.LoadAsync(db, actorEmail, foodDriveId: null, cancellationToken).ConfigureAwait(false);
            if (!actor.IsPlatformAdmin)
            {
                return Outcome.Refused(RefusalReason.Forbidden);
            }

            if (await work().ConfigureAwait(false) is { } refusal)
            {
                return Outcome.Refused(refusal);
            }

            if (changes)
            {
                await db.SaveChangesAsync(cancellationToken).ConfigureAwait(false);
                await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
            }

            return Outcome.Ok();
        }
    }

    /// <summary>A step the system takes by itself, with nobody asking.
    /// <paramref name="work"/> returns whether the step applied.</summary>
    public async Task<bool> SystemStepAsync(long foodDriveId, Func<FoodDrive, bool> work, CancellationToken cancellationToken)
    {
        db.ChangeTracker.Clear();
        var transaction = await db.Database.BeginTransactionAsync(cancellationToken).ConfigureAwait(false);
        await using (transaction.ConfigureAwait(false))
        {
            await db.LockFoodDriveAsync(foodDriveId, cancellationToken).ConfigureAwait(false);
            await SetFoodDriveAsync(foodDriveId, cancellationToken).ConfigureAwait(false);
            var foodDrive = await db.FoodDrives.SingleAsync(d => d.Id == foodDriveId, cancellationToken).ConfigureAwait(false);
            if (!work(foodDrive))
            {
                return false;
            }

            await db.SaveChangesAsync(cancellationToken).ConfigureAwait(false);
            await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
            return true;
        }
    }

    /// <summary>
    /// A person's own roles, with the food drive they are in. The one place a food drive is looked
    /// up from the person instead of named by the request (0024, Consequences): only to show it to
    /// them, never to decide what they may do. The food drive is null if they have no role in one.
    /// </summary>
    public async Task<(Actor Actor, FoodDrive? FoodDrive)> OwnAsync(string email, CancellationToken cancellationToken)
    {
        email = Emails.Normalize(email);
        db.ChangeTracker.Clear();
        var transaction = await db.Database.BeginTransactionAsync(cancellationToken).ConfigureAwait(false);
        await using (transaction.ConfigureAwait(false))
        {
            var foodDrive = await db.FoodDrives.AsNoTracking()
                .SingleOrDefaultAsync(d => db.Users.Any(u => u.Email == email && u.FoodDriveId == d.Id), cancellationToken)
                .ConfigureAwait(false);
            if (foodDrive is not null)
            {
                await SetFoodDriveAsync(foodDrive.Id, cancellationToken).ConfigureAwait(false);
            }

            var actor = await Actor.LoadAsync(db, email, foodDrive?.Id, cancellationToken).ConfigureAwait(false);
            // They may have been removed between the two reads.
            return (actor, actor.Roles.Count == 0 ? null : foodDrive);
        }
    }

    private async Task<Outcome> OnFoodDriveAsync(
        string actorEmail, Slug slug, Func<Actor, bool> allowed, Work<FoodDrive> work, bool changes, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(slug);
        actorEmail = Emails.Normalize(actorEmail);
        db.ChangeTracker.Clear();
        var transaction = await db.Database.BeginTransactionAsync(cancellationToken).ConfigureAwait(false);
        await using (transaction.ConfigureAwait(false))
        {
            // A slug never changes, so the id it gives stays right while waiting for the lock.
            var id = await db.FoodDrives.Where(d => d.Slug == slug.Value).Select(d => (long?)d.Id)
                .SingleOrDefaultAsync(cancellationToken).ConfigureAwait(false);
            if (id is null)
            {
                // Only a platform admin learns that it doesn't exist (0024 D5).
                var stranger = await Actor.LoadAsync(db, actorEmail, foodDriveId: null, cancellationToken).ConfigureAwait(false);
                return Outcome.Refused(stranger.IsPlatformAdmin ? RefusalReason.NotFound : RefusalReason.Forbidden);
            }

            if (changes)
            {
                await db.LockFoodDriveAsync(id.Value, cancellationToken).ConfigureAwait(false);
            }

            await SetFoodDriveAsync(id.Value, cancellationToken).ConfigureAwait(false);
            var actor = await Actor.LoadAsync(db, actorEmail, id, cancellationToken).ConfigureAwait(false);
            if (!allowed(actor))
            {
                return Outcome.Refused(RefusalReason.Forbidden);
            }

            var foodDrive = await db.FoodDrives.SingleAsync(d => d.Id == id, cancellationToken).ConfigureAwait(false);
            if (await work(actor, foodDrive).ConfigureAwait(false) is { } refusal)
            {
                return Outcome.Refused(refusal);
            }

            if (changes)
            {
                await db.SaveChangesAsync(cancellationToken).ConfigureAwait(false);
                await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
            }

            return Outcome.Ok();
        }
    }

    // `true`: only until this transaction ends, so nothing leaks to the connection's next user.
    private Task<int> SetFoodDriveAsync(long id, CancellationToken cancellationToken)
    {
        var value = id.ToString(CultureInfo.InvariantCulture);
        return db.Database.ExecuteSqlAsync($"SELECT set_config('app.food_drive_id', {value}, true)", cancellationToken);
    }
}
