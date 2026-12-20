using MailKit.Security;
using Microsoft.Extensions.Options;
using MimeKit;

namespace FoodDriveHQ.Messaging;

/// <summary>
/// Messaging's settings, read from the <c>Messaging</c> configuration section (for example the
/// environment variable <c>Messaging__MaxAttempts=5</c>). Settings that map to a constant of
/// spec/messaging.qnt name it in their comment; the trace replay (0013) sets the spec's small
/// instance instead. The rest are timing, which the spec leaves out.
/// </summary>
public sealed class MessagingOptions
{
    public const string SectionName = "Messaging";

    /// <summary>Attempts before a message is marked failed (0012 D3). Spec: <c>MAX_ATTEMPTS</c>.</summary>
    public int MaxAttempts { get; set; } = 5;

    /// <summary>How long a worker's claim on a message lasts. When it runs out, another worker
    /// may take the message over (spec: <c>expireLease</c>). Must be longer than
    /// <see cref="SendTimeout"/> (0012: the lease outlasts the provider call).</summary>
    public TimeSpan LeaseDuration { get; set; } = TimeSpan.FromMinutes(5);

    /// <summary>The longest a worker waits for the provider. A worker calls the provider only if
    /// its lease, and the message, will still be good when this has passed.</summary>
    public TimeSpan SendTimeout { get; set; } = TimeSpan.FromSeconds(30);

    /// <summary>The wait before retrying after a transient error, multiplied by the attempts used
    /// so far (1 min, 2 min, 3 min, ...). Zero retries at once.</summary>
    public TimeSpan RetryDelay { get; set; } = TimeSpan.FromMinutes(1);

    /// <summary>How often the worker looks for work when it has none.</summary>
    public TimeSpan PollInterval { get; set; } = TimeSpan.FromSeconds(5);

    /// <summary>Who emails come from.</summary>
    public string FromAddress { get; set; } = "Food Drive HQ <noreply@citywidefooddrive.org>";

    /// <summary>The SMTP server (Mailpit locally, 0017 D10). With no host, no email is sent.</summary>
    public SmtpOptions Smtp { get; set; } = new();
}

/// <summary>Where email goes: an SMTP server.</summary>
public sealed class SmtpOptions
{
    /// <summary>Empty means email is switched off: messages wait in the outbox.</summary>
    public string? Host { get; set; }

    public int Port { get; set; } = 587;

    /// <summary><c>StartTls</c> (the default), <c>SslOnConnect</c>, <c>None</c> (Mailpit) or <c>Auto</c>.</summary>
    public SecureSocketOptions Security { get; set; } = SecureSocketOptions.StartTls;

    /// <summary>Empty means no authentication.</summary>
    public string? UserName { get; set; }

    public string? Password { get; set; }
}

/// <summary>Refuses settings that would switch a rule off, so the app doesn't start with them.</summary>
internal sealed class MessagingOptionsValidator : IValidateOptions<MessagingOptions>
{
    public ValidateOptionsResult Validate(string? name, MessagingOptions options)
    {
        var failures = new List<string>();
        var section = MessagingOptions.SectionName;

        if (options.MaxAttempts < 1)
        {
            failures.Add($"{section}:{nameof(options.MaxAttempts)} must be at least 1.");
        }

        if (options.SendTimeout <= TimeSpan.Zero)
        {
            failures.Add($"{section}:{nameof(options.SendTimeout)} must be more than zero.");
        }

        if (options.LeaseDuration <= options.SendTimeout)
        {
            failures.Add($"{section}:{nameof(options.LeaseDuration)} must be longer than {nameof(options.SendTimeout)} (0012).");
        }

        if (options.RetryDelay < TimeSpan.Zero)
        {
            failures.Add($"{section}:{nameof(options.RetryDelay)} can't be negative.");
        }

        if (options.PollInterval <= TimeSpan.Zero)
        {
            failures.Add($"{section}:{nameof(options.PollInterval)} must be more than zero.");
        }

        if (!MailboxAddress.TryParse(options.FromAddress, out _))
        {
            failures.Add($"{section}:{nameof(options.FromAddress)} isn't an email address.");
        }

        if (options.Smtp.Port is < 1 or > 65535)
        {
            failures.Add($"{section}:Smtp:{nameof(options.Smtp.Port)} must be a port number.");
        }

        return failures.Count == 0 ? ValidateOptionsResult.Success : ValidateOptionsResult.Fail(failures);
    }
}
