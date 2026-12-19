using Microsoft.Extensions.Options;

namespace FoodDriveHQ.SignIn;

/// <summary>
/// Sign-in's limits, read from the <c>SignIn</c> configuration section (for example the
/// environment variable <c>SignIn__CodeLifetime=00:10:00</c>). The defaults are the values
/// decided in 0017; the trace replay (0013) sets the spec's small instance instead. Each
/// maps to a constant of spec/signin.qnt, named in its comment.
/// </summary>
public sealed class SignInOptions
{
    public const string SectionName = "SignIn";

    /// <summary>How long a code works after it is issued. Spec: <c>CODE_TTL</c> (0017 D1).</summary>
    public TimeSpan CodeLifetime { get; set; } = TimeSpan.FromMinutes(10);

    /// <summary>Wrong tries that kill a code. Spec: <c>MAX_TRIES</c> (0017 D2).</summary>
    public int MaxWrongTries { get; set; } = 5;

    /// <summary>Codes one email may ask for within <see cref="CodeRequestWindow"/>.
    /// Spec: <c>MAX_REQUESTS</c> (0017 D4).</summary>
    public int MaxCodeRequestsPerEmail { get; set; } = 5;

    /// <summary>Codes one IP address may ask for within <see cref="CodeRequestWindow"/>, for any
    /// emails. Not in the spec (0017 D4: it guards against abuse).</summary>
    public int MaxCodeRequestsPerIpAddress { get; set; } = 20;

    /// <summary>The window both request limits count over. Spec: <c>REQUEST_WINDOW</c> (0017 D4).</summary>
    public TimeSpan CodeRequestWindow { get; set; } = TimeSpan.FromHours(1);

    /// <summary>A session ends after this long unused. Spec: <c>SESSION_IDLE</c> (0017 D7).</summary>
    public TimeSpan SessionIdleTimeout { get; set; } = TimeSpan.FromDays(90);
}

/// <summary>Refuses settings that would switch a rule off, so the app doesn't start with them.</summary>
internal sealed class SignInOptionsValidator : IValidateOptions<SignInOptions>
{
    public ValidateOptionsResult Validate(string? name, SignInOptions options)
    {
        var failures = new List<string>();

        void Positive(TimeSpan value, string setting)
        {
            if (value <= TimeSpan.Zero)
            {
                failures.Add($"{SignInOptions.SectionName}:{setting} must be more than zero.");
            }
        }

        void AtLeastOne(int value, string setting)
        {
            if (value < 1)
            {
                failures.Add($"{SignInOptions.SectionName}:{setting} must be at least 1.");
            }
        }

        Positive(options.CodeLifetime, nameof(options.CodeLifetime));
        AtLeastOne(options.MaxWrongTries, nameof(options.MaxWrongTries));
        AtLeastOne(options.MaxCodeRequestsPerEmail, nameof(options.MaxCodeRequestsPerEmail));
        AtLeastOne(options.MaxCodeRequestsPerIpAddress, nameof(options.MaxCodeRequestsPerIpAddress));
        Positive(options.CodeRequestWindow, nameof(options.CodeRequestWindow));
        Positive(options.SessionIdleTimeout, nameof(options.SessionIdleTimeout));

        return failures.Count == 0 ? ValidateOptionsResult.Success : ValidateOptionsResult.Fail(failures);
    }
}
