namespace FoodDriveHQ.SignIn;

/// <summary>
/// Who may sign in: an email that holds an assignment (0014 D7). Access owns that answer;
/// the app supplies it. It is called inside the sign-in operation's transaction, on the
/// request's shared connection (0016 D2, D3).
/// </summary>
public interface IInvitedEmails
{
    /// <summary>Whether <paramref name="email"/> (normalized: trimmed, lower case) is invited.</summary>
    Task<bool> IsInvitedAsync(string email, CancellationToken cancellationToken);
}

/// <summary>
/// Hands the sign-in code email to the outbox (0012, 0017 D10), in the operation's transaction
/// (0016 D2): if the request rolls back, no email is queued. Messaging owns the outbox; the app
/// supplies it.
/// </summary>
public interface ISignInCodeOutbox
{
    Task EnqueueAsync(SignInCodeEmail email, CancellationToken cancellationToken);
}

/// <summary>The sign-in code email: the spec's <c>Message</c>. It must not be delivered after
/// <paramref name="ExpiresAt"/>, when the code stops working (0012 D2).</summary>
public sealed record SignInCodeEmail(string To, string Digits, DateTimeOffset ExpiresAt);
