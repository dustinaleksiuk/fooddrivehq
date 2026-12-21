using System.Globalization;
using FoodDriveHQ.Messaging;
using FoodDriveHQ.Messaging.Operations;
using FoodDriveHQ.SignIn;
using FoodDriveHQ.Web.Emails;

namespace FoodDriveHQ.Web;

/// <summary>
/// Puts sign-in's code email in Messaging's outbox (0012, 0017 D10), in the sign-in request's
/// transaction (0016 D2): both modules write on the request's shared connection.
/// The email expires with the code, so a late retry never delivers a dead code (0012 D2).
/// </summary>
internal sealed class SignInCodeOutbox(RequestMessage requestMessage, EmailRenderer emails, TimeProvider time) : ISignInCodeOutbox
{
    public const string Kind = "SignInCode";
    public const string Subject = "Your Food Drive HQ sign-in code";

    public async Task EnqueueAsync(SignInCodeEmail email, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(email);
        var minutes = (int)Math.Round((email.ExpiresAt - time.GetUtcNow()).TotalMinutes);
        var text = string.Create(CultureInfo.InvariantCulture, $"""
            Your Food Drive HQ sign-in code is {email.Digits}.

            It works once, for {minutes} minutes. If you didn't ask for it, you can ignore this email.
            """);
        // Rendered once, here, so every retry sends the same email (0022 D6).
        var html = await emails.RenderAsync<SignInCodeEmailHtml>(new Dictionary<string, object?>
        {
            [nameof(SignInCodeEmailHtml.Digits)] = email.Digits,
            [nameof(SignInCodeEmailHtml.Minutes)] = minutes,
        }).ConfigureAwait(false);
        await requestMessage.HandleAsync(
            new OutgoingEmail(Kind, email.To, Subject, text, html), email.ExpiresAt, cancellationToken)
            .ConfigureAwait(false);
    }
}
