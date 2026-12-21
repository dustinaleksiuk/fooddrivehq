using MailKit;
using MailKit.Net.Smtp;
using Microsoft.Extensions.Options;
using MimeKit;

namespace FoodDriveHQ.Messaging.Delivery;

/// <summary>
/// Sends email over SMTP with MailKit: to Mailpit locally (0017 D10). One connection per email;
/// volumes are small.
/// </summary>
internal sealed class SmtpEmailSender(IOptions<MessagingOptions> options) : IEmailSender
{
    private readonly MessagingOptions options = options.Value;

    public bool IsConfigured => !string.IsNullOrWhiteSpace(options.Smtp.Host);

    public async Task<SendResult> SendAsync(EmailToSend email, CancellationToken cancellationToken)
    {
        var smtp = options.Smtp;
        var host = smtp.Host ?? throw new InvalidOperationException("Messaging:Smtp:Host isn't set.");
        // Text and HTML together as multipart/alternative (0022 D5); the client shows the best it can.
        var body = new BodyBuilder { TextBody = email.Body, HtmlBody = email.HtmlBody };
        var message = new MimeMessage
        {
            Subject = email.Subject,
            Body = body.ToMessageBody(),
        };
        message.From.Add(MailboxAddress.Parse(options.FromAddress));
        // An unparseable address can never be delivered.
        if (!MailboxAddress.TryParse(email.To, out var to))
        {
            return new SendResult(SendAnswer.Permanent, $"Not an email address: {email.To}");
        }

        message.To.Add(to);
        message.MessageId = $"message-{email.MessageId}@fooddrivehq";

        using var client = new SmtpClient();
        try
        {
            await client.ConnectAsync(host, smtp.Port, smtp.Security, cancellationToken).ConfigureAwait(false);
            if (!string.IsNullOrEmpty(smtp.UserName))
            {
                await client.AuthenticateAsync(smtp.UserName, smtp.Password ?? "", cancellationToken).ConfigureAwait(false);
            }

            await client.SendAsync(message, cancellationToken).ConfigureAwait(false);
        }
        catch (SmtpCommandException e)
        {
            return Classify(e);
        }

        // The server has the message; a failure to say goodbye changes nothing.
        try
        {
            await client.DisconnectAsync(quit: true, cancellationToken).ConfigureAwait(false);
        }
        catch (Exception e) when (e is IOException or ServiceNotConnectedException or SmtpProtocolException or OperationCanceledException)
        {
        }

        return new SendResult(SendAnswer.Delivered);
    }

    /// <summary>
    /// A 5xx refusal of the recipient or the message is permanent (0012 D3: an invalid address).
    /// Everything else is transient: 4xx answers, and refusals of our sender or our login, which
    /// are our setup's fault, not the message's.
    /// </summary>
    internal static SendResult Classify(SmtpCommandException e)
    {
        var permanent = (int)e.StatusCode >= 500
            && e.ErrorCode is SmtpErrorCode.RecipientNotAccepted or SmtpErrorCode.MessageNotAccepted;
        return new SendResult(permanent ? SendAnswer.Permanent : SendAnswer.Transient, $"SMTP {(int)e.StatusCode}: {e.Message}");
    }
}
