using System.Diagnostics.CodeAnalysis;
using System.Net.Mail;

namespace FoodDriveHQ.Web;

/// <summary>Checks that what someone typed is one plain email address, before a module sees it.</summary>
internal static class EmailInput
{
    // The longest address SMTP allows.
    private const int MaxLength = 254;

    public static bool TryParse(string? typed, [NotNullWhen(true)] out string? email)
    {
        email = null;
        var trimmed = typed?.Trim();
        if (string.IsNullOrEmpty(trimmed) || trimmed.Length > MaxLength)
        {
            return false;
        }

        // Only a bare address (no display name such as "Pat <pat@example.org>", no list), with a
        // dot in its domain, since every address we send to is on the internet.
        if (!MailAddress.TryCreate(trimmed, out var parsed) || parsed.Address != trimmed || !parsed.Host.Contains('.', StringComparison.Ordinal))
        {
            return false;
        }

        email = trimmed;
        return true;
    }
}
