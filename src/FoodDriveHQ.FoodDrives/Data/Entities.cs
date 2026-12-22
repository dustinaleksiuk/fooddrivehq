namespace FoodDriveHQ.FoodDrives.Data;

/// <summary>Where a food drive is in its year (0004). The access spec tells only Off-season from
/// the rest; it is stored once, here, for every module (0024 D1).</summary>
internal enum Phase
{
    OffSeason,
    Upcoming,
    Open,
    Closed,
}

/// <summary>A food drive: the tenant (0001). Starts in Off-season (0004).</summary>
internal sealed class FoodDrive
{
    public long Id { get; set; }

    public required string Name { get; set; }

    /// <summary>Its name in the URL (0024 D4). Unique, and never changes.</summary>
    public required string Slug { get; set; }

    public Phase Phase { get; set; }
}

/// <summary>
/// A person, by email (0005 D5). They exist while they hold a role somewhere: losing the last
/// one deletes this row (0024 D3).
/// </summary>
internal sealed class User
{
    public long Id { get; set; }

    /// <summary>Trimmed and lower case, like sign-in's.</summary>
    public required string Email { get; set; }

    /// <summary>The one food drive their roles are in (0001); null while they have none, which
    /// only a platform admin can be. <b>Null doesn't make anyone a platform admin:</b> only a
    /// row in <c>platform_admins</c> does (0024 D2).</summary>
    public long? FoodDriveId { get; set; }
}

/// <summary>Makes a person a platform admin. A table of its own because the role belongs to no
/// food drive (0024 D2).</summary>
internal sealed class PlatformAdmin
{
    public long UserId { get; set; }
}

/// <summary>A role someone was given in a food drive: the spec's <c>Assignment</c>. The only
/// table here under row-level security (0024 D2, D5).</summary>
internal sealed class Assignment
{
    public long Id { get; set; }

    public long UserId { get; set; }

    public long FoodDriveId { get; set; }

    public FoodDriveRole Role { get; set; }

    /// <summary>For Staff, whether they may use the call centre now; null for other roles. The
    /// spec's <c>inactiveStaff</c> holds those where it is false.</summary>
    public bool? StaffActive { get; set; }
}
