using System.Security.Cryptography;
using System.Text;
using FoodDriveHQ.SignIn.Data;
using Microsoft.EntityFrameworkCore;

namespace FoodDriveHQ.SignIn;

/// <summary>Emails are compared trimmed and in lower case; plus addresses stay distinct (0017 D6).</summary>
internal static class Emails
{
    public static string Normalize(string email)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(email);
        return email.Trim().ToLowerInvariant();
    }
}

/// <summary>Makes the six digits of a code. Replaced in the trace replay so codes are predictable.</summary>
internal interface ICodeGenerator
{
    string NewDigits();
}

/// <summary>Six digits from a cryptographic random generator (0017 D1).</summary>
internal sealed class RandomCodeGenerator : ICodeGenerator
{
    public string NewDigits() =>
        RandomNumberGenerator.GetInt32(0, 1_000_000).ToString("D6", System.Globalization.CultureInfo.InvariantCulture);
}

/// <summary>Session tokens: 32 random bytes in the cookie; only their SHA-256 is stored (0017 D7).</summary>
internal static class SessionTokens
{
    public static (string Token, byte[] Hash) New()
    {
        var token = Convert.ToBase64String(RandomNumberGenerator.GetBytes(32))
            .TrimEnd('=').Replace('+', '-').Replace('/', '_');
        return (token, Hash(token));
    }

    public static byte[] Hash(string token) => SHA256.HashData(Encoding.UTF8.GetBytes(token));

    public static Session Create(string email, DateTimeOffset now, out string token)
    {
        (token, var hash) = New();
        return new Session { TokenHash = hash, Email = email, CreatedAt = now, LastUsedAt = now };
    }
}

internal static class SignInDbContextExtensions
{
    /// <summary>
    /// Holds a lock on one email until the transaction ends, so two requests for the same email
    /// (two code requests, or two tries at a code) run one after the other. Without it, both could
    /// count the same recent requests and pass the limit, or both read the same number of tries.
    /// </summary>
    public static Task LockEmailAsync(this SignInDbContext db, string email, CancellationToken cancellationToken)
    {
        var key = "signin:" + email;
        return db.Database.ExecuteSqlAsync($"SELECT pg_advisory_xact_lock(hashtextextended({key}, 0))", cancellationToken);
    }
}
