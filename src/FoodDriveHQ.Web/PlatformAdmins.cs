using FoodDriveHQ.FoodDrives.Operations;
using Microsoft.Extensions.Options;

namespace FoodDriveHQ.Web;

/// <summary>
/// The first platform admins, from configuration (0024 D6; <c>PLATFORM_ADMINS</c> in
/// access.qnt): the section <c>Access</c>, for example the environment variable
/// <c>Access__PlatformAdmins__0=pat@example.org</c>. Read only while there are no platform
/// admins; after that they are added and removed in the app.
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

internal static class PlatformAdminsStartup
{
    /// <summary>Adds the configured platform admins if there are none yet (0024 D6).</summary>
    public static async Task AddFirstPlatformAdminsAsync(this WebApplication app)
    {
        var configured = app.Services.GetRequiredService<IOptions<AccessOptions>>().Value.PlatformAdmins;
        var scope = app.Services.CreateAsyncScope();
        await using (scope.ConfigureAwait(false))
        {
            var result = await scope.ServiceProvider.GetRequiredService<AddFirstPlatformAdmins>()
                .HandleAsync(configured, app.Lifetime.ApplicationStopping).ConfigureAwait(false);
            switch (result)
            {
                case FirstPlatformAdmins.Added:
                    Log.AddedFirstPlatformAdmins(app.Logger);
                    break;
                case FirstPlatformAdmins.NobodyConfigured:
                    Log.NoPlatformAdmins(app.Logger);
                    break;
                default:
                    break;
            }
        }
    }
}
