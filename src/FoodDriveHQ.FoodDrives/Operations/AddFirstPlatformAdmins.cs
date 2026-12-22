using FoodDriveHQ.FoodDrives.Data;
using Microsoft.EntityFrameworkCore;

namespace FoodDriveHQ.FoodDrives.Operations;

/// <summary>
/// Makes the configured people platform admins while there are none (0024 D6). Spec: the
/// <c>PLATFORM_ADMINS</c> that <c>init</c> starts with (access.qnt). The app runs it at every
/// start; once there is a platform admin it changes nothing, so one removed in the app stays removed.
/// </summary>
public sealed class AddFirstPlatformAdmins
{
    private readonly FoodDrivesDbContext db;

    internal AddFirstPlatformAdmins(FoodDrivesDbContext db) => this.db = db;

    /// <param name="emails">The configured emails; normalized here. May be empty.</param>
    public async Task<FirstPlatformAdmins> HandleAsync(IEnumerable<string> emails, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(emails);
        // Sorted, so the locks on people are always taken in the same order.
        var wanted = emails.Select(Emails.Normalize).Distinct(StringComparer.Ordinal).Order(StringComparer.Ordinal).ToList();

        db.ChangeTracker.Clear();
        var transaction = await db.Database.BeginTransactionAsync(cancellationToken).ConfigureAwait(false);
        await using (transaction.ConfigureAwait(false))
        {
            // Two copies of the app starting at once: the second finds the first one's admins.
            await db.LockPlatformAdminsAsync(cancellationToken).ConfigureAwait(false);
            if (await db.PlatformAdmins.AnyAsync(cancellationToken).ConfigureAwait(false))
            {
                return FirstPlatformAdmins.AlreadyThere;
            }

            if (wanted.Count == 0)
            {
                return FirstPlatformAdmins.NobodyConfigured;
            }

            foreach (var email in wanted)
            {
                await db.LockPersonAsync(email, cancellationToken).ConfigureAwait(false);
                var person = await db.FindPersonAsync(email, cancellationToken).ConfigureAwait(false);
                if (person is null)
                {
                    person = new User { Email = email };
                    db.Users.Add(person);
                    await db.SaveChangesAsync(cancellationToken).ConfigureAwait(false);
                }

                db.PlatformAdmins.Add(new PlatformAdmin { UserId = person.Id });
            }

            await db.SaveChangesAsync(cancellationToken).ConfigureAwait(false);
            await transaction.CommitAsync(cancellationToken).ConfigureAwait(false);
            return FirstPlatformAdmins.Added;
        }
    }
}

/// <summary>What <see cref="AddFirstPlatformAdmins"/> found or did.</summary>
public enum FirstPlatformAdmins
{
    /// <summary>There were none; the configured people are platform admins now.</summary>
    Added,

    /// <summary>There are platform admins already, so the configuration was ignored.</summary>
    AlreadyThere,

    /// <summary>There are none and none are configured, so nobody can sign in.</summary>
    NobodyConfigured,
}
