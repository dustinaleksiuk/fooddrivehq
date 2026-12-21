using FoodDriveHQ.SignIn;
using Microsoft.Extensions.Options;

namespace FoodDriveHQ.Web;

/// <summary>
/// The first platform admins, from configuration (0017 D9; <c>PLATFORM_ADMINS</c> in
/// access.qnt): the section <c>Access</c>, for example the environment variable
/// <c>Access__PlatformAdmins__0=pat@example.org</c>. A stand-in until the Access module
/// exists; its section name is the one that module will read.
/// </summary>
internal sealed class AccessOptions
{
    public const string SectionName = "Access";

    public List<string> PlatformAdmins { get; } = [];
}

/// <summary>Refuses anything in <see cref="AccessOptions.PlatformAdmins"/> that isn't an email
/// address, so a typo stops the app instead of locking someone out quietly.</summary>
internal sealed class AccessOptionsValidator : IValidateOptions<AccessOptions>
{
    public ValidateOptionsResult Validate(string? name, AccessOptions options)
    {
        var bad = options.PlatformAdmins.Where(e => !EmailInput.TryParse(e, out _)).ToList();
        return bad.Count == 0
            ? ValidateOptionsResult.Success
            : ValidateOptionsResult.Fail($"{AccessOptions.SectionName}:PlatformAdmins holds something that isn't an email address: {string.Join(", ", bad)}");
    }
}

/// <summary>
/// Until Access exists, the only people with an assignment are the platform admins from
/// configuration, so they are the only ones invited (0014 D7).
/// </summary>
internal sealed class ConfiguredPlatformAdmins : IInvitedEmails
{
    private readonly HashSet<string> admins;

    public ConfiguredPlatformAdmins(IOptions<AccessOptions> options)
    {
        ArgumentNullException.ThrowIfNull(options);
        // Compared like sign-in compares emails: trimmed, lower case (0017 D6).
        admins = options.Value.PlatformAdmins.Select(e => e.Trim().ToLowerInvariant()).ToHashSet(StringComparer.Ordinal);
    }

    public int Count => admins.Count;

    public bool IsPlatformAdmin(string email) => admins.Contains(email.Trim().ToLowerInvariant());

    public Task<bool> IsInvitedAsync(string email, CancellationToken cancellationToken) => Task.FromResult(IsPlatformAdmin(email));
}
