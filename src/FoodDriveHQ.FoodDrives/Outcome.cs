namespace FoodDriveHQ.FoodDrives;

/// <summary>Why the module refused a request: the spec's <c>Reason</c> (access.qnt, 0014).
/// Permission is checked first, so outside someone's reach the answer is always
/// <see cref="Forbidden"/>. The reasons about regions, areas and drivers come with them.</summary>
public enum RefusalReason
{
    /// <summary>Outside the person's reach, or they hold no fitting role.</summary>
    Forbidden,

    /// <summary>The food drive or the staff role doesn't exist.</summary>
    NotFound,

    /// <summary>Removing the last platform admin.</summary>
    LastPlatformAdmin,

    /// <summary>The last food drive admin removing their own role (0010 D8).</summary>
    LastFoodDriveAdmin,

    /// <summary>The person is in another food drive (0001).</summary>
    OtherFoodDrive,

    /// <summary>The email holds no role anywhere (0014 D7).</summary>
    NotInvited,

    /// <summary>Starting an event while one is running.</summary>
    EventAlreadyStarted,

    /// <summary>Entering Off-season when already in it.</summary>
    NoEventRunning,

    /// <summary>Removing someone's only role: remove the person instead (0024 D3).</summary>
    LastRole,

    /// <summary>Another food drive has this slug (0024 D4).</summary>
    SlugTaken,
}

/// <summary>The spec's <c>Result</c>: Ok, or refused with a reason. Asking for what is already
/// true is Ok and changes nothing.</summary>
public readonly record struct Outcome(RefusalReason? Refusal)
{
    public bool IsOk => Refusal is null;

    public static Outcome Ok() => default;

    public static Outcome Refused(RefusalReason reason) => new(reason);
}

/// <summary>The spec's <c>Result</c> for an operation that shows something when it isn't refused.</summary>
public readonly record struct Outcome<T>(T? Value, RefusalReason? Refusal)
    where T : class
{
    public bool IsOk => Refusal is null;
}
