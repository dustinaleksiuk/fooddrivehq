namespace FoodDriveHQ.SignIn;

/// <summary>Why the module refused a request: the spec's <c>Reason</c> (signin.qnt, 0013 D5).</summary>
public enum RefusalReason
{
    /// <summary>Too many codes asked for within the window (0017 D4).</summary>
    TooManyRequests,

    /// <summary>Wrong, old, used, expired or dead code, or no code at all. One answer for all (0017 D5).</summary>
    CodeInvalid,

    /// <summary>The email is proven but holds no assignment (0014 D7).</summary>
    NotInvited,

    /// <summary>The provider doesn't vouch for the email (0017 D6).</summary>
    EmailNotVerified,

    /// <summary>Unknown, signed out, or idle too long (0017 D7).</summary>
    SessionInvalid,
}

/// <summary>The spec's <c>Result</c> for an operation that returns nothing more: Ok, or refused with a reason.</summary>
public readonly record struct Outcome(RefusalReason? Refusal)
{
    public bool IsOk => Refusal is null;

    public static Outcome Ok() => default;

    public static Outcome Refused(RefusalReason reason) => new(reason);
}

/// <summary>The spec's <c>Result</c> for an operation that returns a value when it succeeds.</summary>
public readonly record struct Outcome<T>(T? Value, RefusalReason? Refusal)
    where T : class
{
    public bool IsOk => Refusal is null;
}

/// <summary>Builds <see cref="Outcome{T}"/> values.</summary>
public static class Outcomes
{
    public static Outcome<T> Ok<T>(T value)
        where T : class => new(value, null);

    public static Outcome<T> Refused<T>(RefusalReason reason)
        where T : class => new(null, reason);
}

/// <summary>A new session: the token goes in the cookie (0017 D7). Only its hash is stored.</summary>
public sealed record NewSession(string Token);

/// <summary>Who a live session belongs to: a normalized email. What they may do is Access's
/// question, asked on every request (0014 D7).</summary>
public sealed record SessionUser(string Email);
