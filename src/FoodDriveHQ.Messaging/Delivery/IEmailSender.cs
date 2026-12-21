namespace FoodDriveHQ.Messaging.Delivery;

/// <summary>Hands one email to the provider (Mailpit locally, Mailjet later). Replaced by a
/// fake in the trace replay, which gives the answer the trace chose (0013 D4).</summary>
internal interface IEmailSender
{
    /// <summary>
    /// Sends <paramref name="email"/> and says what the provider answered. Throws when there was
    /// no answer (timeout, dropped connection); the caller treats that as a transient error,
    /// since the email may or may not have gone out (spec: <c>LostAnswer</c>).
    /// </summary>
    Task<SendResult> SendAsync(EmailToSend email, CancellationToken cancellationToken);

    /// <summary>Whether email is switched on (an SMTP host is set).</summary>
    bool IsConfigured { get; }
}

/// <summary>One email as the worker hands it over, with its outbox id. <paramref name="HtmlBody"/>
/// is null for a text-only email.</summary>
internal sealed record EmailToSend(long MessageId, string To, string Subject, string Body, string? HtmlBody = null);

/// <summary>The provider's answer: the spec's <c>Answer</c>, less <c>LostAnswer</c>, which a
/// worker can't tell from a transient error.</summary>
internal enum SendAnswer
{
    /// <summary>The provider took the message.</summary>
    Delivered,

    /// <summary>Try again later: provider down, rate limit, no answer (0012 D3).</summary>
    Transient,

    /// <summary>Never going to work: an invalid address (0012 D3).</summary>
    Permanent,
}

/// <summary>The answer, and for a failure what the provider said.</summary>
internal sealed record SendResult(SendAnswer Answer, string? Error = null);
