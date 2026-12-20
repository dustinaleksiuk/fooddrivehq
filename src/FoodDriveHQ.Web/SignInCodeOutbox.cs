using System.Globalization;
using FoodDriveHQ.Messaging;
using FoodDriveHQ.Messaging.Operations;
using FoodDriveHQ.SignIn;

namespace FoodDriveHQ.Web;

/// <summary>
/// Puts sign-in's code email in Messaging's outbox (0012, 0017 D10), in the sign-in request's
/// transaction (0016 D2): both modules write on the request's shared connection.
/// The email expires with the code, so a late retry never delivers a dead code (0012 D2).
/// </summary>
internal sealed class SignInCodeOutbox(RequestMessage requestMessage, TimeProvider time) : ISignInCodeOutbox
{
    public const string Kind = "SignInCode";

    public async Task EnqueueAsync(SignInCodeEmail email, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(email);
        var minutes = (int)Math.Round((email.ExpiresAt - time.GetUtcNow()).TotalMinutes);
        var body = string.Create(CultureInfo.InvariantCulture, $"""
            Your Food Drive HQ sign-in code is {email.Digits}.

            It works once, for {minutes} minutes. If you didn't ask for it, you can ignore this email.
            """);
        await requestMessage.HandleAsync(
            new OutgoingEmail(Kind, email.To, "Your Food Drive HQ sign-in code", body), email.ExpiresAt, cancellationToken)
            .ConfigureAwait(false);
    }
}
