using FoodDriveHQ.Messaging.Delivery;
using Microsoft.Extensions.Logging;

namespace FoodDriveHQ.Messaging;

/// <summary>The module's log messages, generated at compile time.</summary>
internal static partial class Log
{
    [LoggerMessage(Level = LogLevel.Warning, Message = "Messaging:Smtp:Host isn't set, so no email is sent. Messages wait in the outbox.")]
    public static partial void EmailSwitchedOff(ILogger logger);

    [LoggerMessage(Level = LogLevel.Error, Message = "The outbox worker's round failed; trying again in {PollInterval}.")]
    public static partial void RoundFailed(ILogger logger, Exception exception, TimeSpan pollInterval);

    [LoggerMessage(Level = LogLevel.Warning, Message = "No answer from the provider for message {MessageId}, attempt {Attempt}.")]
    public static partial void NoAnswer(ILogger logger, Exception exception, long messageId, int attempt);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Lost the lease on message {MessageId} before recording {Answer}.")]
    public static partial void LostLease(ILogger logger, long messageId, SendAnswer answer);

    [LoggerMessage(Level = LogLevel.Warning, Message = "Message {MessageId}, attempt {Attempt}: {Answer}. {Error}")]
    public static partial void NotDelivered(ILogger logger, long messageId, int attempt, SendAnswer answer, string? error);
}
