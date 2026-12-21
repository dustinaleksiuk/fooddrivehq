namespace FoodDriveHQ.Web;

internal static partial class Log
{
    [LoggerMessage(Level = LogLevel.Warning, Message = "No platform admins are configured (Access:PlatformAdmins), so nobody can sign in.")]
    public static partial void NoPlatformAdmins(ILogger logger);
}
