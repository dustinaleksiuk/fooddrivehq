namespace FoodDriveHQ.SignIn.Data;

/// <summary>A signed-in session: the spec's <c>Session</c> (0017 D7).</summary>
internal sealed class Session
{
    public long Id { get; set; }

    /// <summary>SHA-256 of the random token in the cookie. The token itself is never stored,
    /// so a copy of the database (a backup, 0009) can't be used to sign in.</summary>
    public required byte[] TokenHash { get; set; }

    /// <summary>Who signed in, normalized like <see cref="Code.Email"/>.</summary>
    public required string Email { get; set; }

    public DateTimeOffset CreatedAt { get; set; }

    /// <summary>Renewed on each use; the session ends after <c>SessionIdleTimeout</c> unused.</summary>
    public DateTimeOffset LastUsedAt { get; set; }

    /// <summary>Set when the person signs out; the spec's <c>ended</c>. Never cleared.</summary>
    public DateTimeOffset? EndedAt { get; set; }
}
