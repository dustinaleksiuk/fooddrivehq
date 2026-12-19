namespace FoodDriveHQ.SignIn.Data;

/// <summary>
/// One accepted request for a code, invited or not: the spec's <c>requests</c> (0017 D4).
/// Refused requests are not stored, so they don't count. The IP address serves the per-IP
/// limit, which is not in the spec.
/// </summary>
internal sealed class CodeRequest
{
    public long Id { get; set; }

    /// <summary>Normalized like <see cref="Code.Email"/>.</summary>
    public required string Email { get; set; }

    /// <summary>Where the request came from; null when there is none (the harness).</summary>
    public System.Net.IPAddress? IpAddress { get; set; }

    public DateTimeOffset RequestedAt { get; set; }
}
