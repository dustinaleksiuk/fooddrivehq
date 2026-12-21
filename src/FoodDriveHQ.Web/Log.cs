namespace FoodDriveHQ.Web;

internal static partial class Log
{
    [LoggerMessage(Level = LogLevel.Warning, Message = "No platform admins are configured (Access:PlatformAdmins), so nobody can sign in.")]
    public static partial void NoPlatformAdmins(ILogger logger);

    [LoggerMessage(Level = LogLevel.Information, Message = "The database is up to date.")]
    public static partial void DatabaseUpToDate(ILogger logger);

    [LoggerMessage(Level = LogLevel.Critical, Message = "The database migrations failed.")]
    public static partial void MigrationFailed(ILogger logger, Exception exception);
}
