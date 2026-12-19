namespace FoodDriveHQ.SignIn.Data;

/// <summary>An emailed one-time code: the spec's <c>Code</c> (signin.qnt, 0017 D1-D3).</summary>
internal sealed class Code
{
    public long Id { get; set; }

    /// <summary>Normalized: trimmed and lower case (0017 D6). Plus addresses stay distinct.</summary>
    public required string Email { get; set; }

    /// <summary>The six digits sent by email (0017 D1).</summary>
    public required string Digits { get; set; }

    /// <summary>The code works until <c>IssuedAt + CodeLifetime</c> (spec: <c>codeLive</c>).</summary>
    public DateTimeOffset IssuedAt { get; set; }

    /// <summary>Wrong tries so far (0017 D2).</summary>
    public int Tries { get; set; }

    public CodeStatus Status { get; set; }

    /// <summary>Postgres's <c>xmin</c>, for optimistic concurrency (0016 D8): two wrong tries
    /// at once must both count.</summary>
    public uint Version { get; set; }
}

/// <summary>The spec's <c>CodeStatus</c>, stored by name. Expiry is not a status.</summary>
internal enum CodeStatus
{
    Waiting,
    Used,
    Cancelled,
    Dead,
}
