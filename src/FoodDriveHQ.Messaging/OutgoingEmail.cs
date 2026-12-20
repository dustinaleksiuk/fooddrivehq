namespace FoodDriveHQ.Messaging;

/// <summary>
/// An email another module wants sent: what the outbox stores besides the spec's rules. The
/// rules don't depend on any of it (messaging.qnt leaves content and recipients out).
/// </summary>
/// <param name="Kind">What kind of message it is, for people reading the outbox (for example <c>SignInCode</c>).</param>
/// <param name="To">One email address.</param>
/// <param name="Subject">The subject line.</param>
/// <param name="Body">Plain text.</param>
public sealed record OutgoingEmail(string Kind, string To, string Subject, string Body);
