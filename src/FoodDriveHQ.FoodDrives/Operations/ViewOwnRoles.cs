namespace FoodDriveHQ.FoodDrives.Operations;

/// <summary>
/// What a signed-in person is told about themselves: their roles and their food drive. Not a step
/// of the spec: it reads only the asker's own assignments, so there is nothing to refuse (0024,
/// Consequences).
/// </summary>
public sealed class ViewOwnRoles
{
    private readonly Requests requests;

    internal ViewOwnRoles(Requests requests) => this.requests = requests;

    public async Task<OwnRoles> HandleAsync(string email, CancellationToken cancellationToken)
    {
        var (actor, foodDrive) = await requests.OwnAsync(email, cancellationToken).ConfigureAwait(false);
        return new OwnRoles(
            actor.IsPlatformAdmin,
            foodDrive?.Name,
            [.. actor.Roles.OrderBy(r => r.Role).Select(r => new OwnRole(r.Role, r.StaffActive))]);
    }
}

/// <summary>A person's roles.</summary>
/// <param name="IsPlatformAdmin">Whether they are a platform admin.</param>
/// <param name="FoodDriveName">The one food drive <paramref name="Roles"/> are in (0001); null with no roles there.</param>
/// <param name="Roles">Their roles in that food drive.</param>
public sealed record OwnRoles(bool IsPlatformAdmin, string? FoodDriveName, IReadOnlyList<OwnRole> Roles);

/// <param name="Role">The role.</param>
/// <param name="StaffActive">For Staff, whether they may use the call centre now (0005 D12); null for other roles.</param>
public sealed record OwnRole(FoodDriveRole Role, bool? StaffActive);
