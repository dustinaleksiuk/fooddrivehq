using FoodDriveHQ.Messaging;
using FoodDriveHQ.Messaging.Delivery;
using MailKit.Net.Smtp;
using MailKit.Security;
using Microsoft.Extensions.Options;

namespace FoodDriveHQ.Tests.Messaging;

public sealed class SmtpEmailSenderTests(RunningApp running)
{
    private static CancellationToken Cancel => TestContext.Current.CancellationToken;

    [Fact]
    public async Task AnEmailReachesMailpit()
    {
        using var mailpit = new Mailpit(running);
        var sender = Sender(mailpit.Smtp.Host, mailpit.Smtp.Port);
        var to = $"smtp-{Guid.NewGuid():N}@example.org";

        var result = await sender.SendAsync(new EmailToSend(7, to, "Testing", "Hello from the test."), Cancel);

        Assert.Equal(SendAnswer.Delivered, result.Answer);
        var caught = await mailpit.WaitForEmailToAsync(to, TimeSpan.FromSeconds(10), Cancel);
        Assert.Equal("noreply@citywidefooddrive.org", caught.From);
        Assert.Equal("Testing", caught.Subject);
        Assert.Contains("Hello from the test.", caught.Text, StringComparison.Ordinal);
    }

    [Fact]
    public async Task AnEmailWithHtmlCarriesBothVersions()
    {
        // 0022 D5: HTML with a plain-text alternative, as multipart/alternative.
        using var mailpit = new Mailpit(running);
        var sender = Sender(mailpit.Smtp.Host, mailpit.Smtp.Port);
        var to = $"smtp-html-{Guid.NewGuid():N}@example.org";

        var result = await sender.SendAsync(
            new EmailToSend(8, to, "Testing", "Plain hello.", "<p>HTML <strong>hello</strong>.</p>"), Cancel);

        Assert.Equal(SendAnswer.Delivered, result.Answer);
        var caught = await mailpit.WaitForEmailToAsync(to, TimeSpan.FromSeconds(10), Cancel);
        Assert.Contains("Plain hello.", caught.Text, StringComparison.Ordinal);
        Assert.Contains("<strong>hello</strong>", caught.Html, StringComparison.Ordinal);
    }

    [Fact]
    public async Task AnUnreachableServerThrowsSoTheWorkerRetries()
    {
        // Nothing listens on port 1 on the test machine.
        var sender = Sender("localhost", 1);

        await Assert.ThrowsAnyAsync<Exception>(() => sender.SendAsync(new EmailToSend(1, "a@example.org", "s", "b"), Cancel));
    }

    [Fact]
    public async Task AnAddressThatIsntOneFailsPermanently()
    {
        var result = await Sender("localhost", 1).SendAsync(new EmailToSend(1, "not an address", "s", "b"), Cancel);

        Assert.Equal(SendAnswer.Permanent, result.Answer);
    }

    [Theory]
    [InlineData(SmtpErrorCode.RecipientNotAccepted, SmtpStatusCode.MailboxUnavailable, true)]          // 550
    [InlineData(SmtpErrorCode.MessageNotAccepted, SmtpStatusCode.TransactionFailed, true)]             // 554
    [InlineData(SmtpErrorCode.RecipientNotAccepted, SmtpStatusCode.MailboxBusy, false)]                 // 450
    [InlineData(SmtpErrorCode.MessageNotAccepted, SmtpStatusCode.InsufficientStorage, false)]           // 452
    [InlineData(SmtpErrorCode.SenderNotAccepted, SmtpStatusCode.MailboxUnavailable, false)]             // our sender: our fault
    [InlineData(SmtpErrorCode.UnexpectedStatusCode, SmtpStatusCode.AuthenticationInvalidCredentials, false)] // our login
    public void OnlyARefusedRecipientOrMessageIsPermanent(SmtpErrorCode error, SmtpStatusCode status, bool permanent) =>
        Assert.Equal(
            permanent ? SendAnswer.Permanent : SendAnswer.Transient,
            SmtpEmailSender.Classify(new SmtpCommandException(error, status, "refused")).Answer);

    private static SmtpEmailSender Sender(string host, int port) => new(Options.Create(new MessagingOptions
    {
        Smtp = new SmtpOptions { Host = host, Port = port, Security = SecureSocketOptions.None },
    }));
}
