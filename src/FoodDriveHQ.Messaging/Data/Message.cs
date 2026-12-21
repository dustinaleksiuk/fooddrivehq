namespace FoodDriveHQ.Messaging.Data;

/// <summary>
/// One outgoing message in the outbox: the spec's <c>Row</c> (messaging.qnt, 0012), plus what
/// the spec leaves out (who it goes to and what it says).
/// </summary>
internal sealed class Message
{
    public long Id { get; set; }

    /// <summary>What kind of message it is (for example <c>SignInCode</c>), so a person looking
    /// at the outbox can tell. The rules don't depend on it.</summary>
    public required string Kind { get; set; }

    public required string ToAddress { get; set; }

    public required string Subject { get; set; }

    /// <summary>Plain text.</summary>
    public required string Body { get; set; }

    /// <summary>The HTML version, rendered when the message was requested (0022 D6); null for
    /// a text-only email.</summary>
    public string? HtmlBody { get; set; }

    public DateTimeOffset RequestedAt { get; set; }

    /// <summary>Nothing may be sent at or after this moment (0012 D2). Spec: <c>expiresAt</c>.</summary>
    public DateTimeOffset? ExpiresAt { get; set; }

    public MessageStatus Status { get; set; }

    /// <summary>Attempts used so far; a claim uses one (0012 D3). Spec: <c>attempts</c>.</summary>
    public int Attempts { get; set; }

    /// <summary>Set while <see cref="MessageStatus.InFlight"/>: the token of the worker's lease.
    /// Spec: the token in <c>InFlight(Token)</c>.</summary>
    public long? LeaseToken { get; set; }

    /// <summary>Set while <see cref="MessageStatus.InFlight"/>: when the lease runs out and
    /// another worker may take over. Not in the spec, which lets a lease run out at any time.</summary>
    public DateTimeOffset? LeaseUntil { get; set; }

    /// <summary>No worker claims the message before this moment: the wait before a retry.
    /// Not in the spec (retry timing, 0012).</summary>
    public DateTimeOffset NotBefore { get; set; }

    /// <summary>What went wrong on the last failed attempt, for a person to read.</summary>
    public string? LastError { get; set; }
}

/// <summary>The spec's <c>Status</c>, stored by name. <c>NotRequested</c> is the absence of a row.</summary>
internal enum MessageStatus
{
    Pending,
    InFlight,
    Sent,
    Failed,
    Expired,
}
