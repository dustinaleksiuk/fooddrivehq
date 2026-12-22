namespace FoodDriveHQ.Web;

internal static partial class Log
{
    [LoggerMessage(Level = LogLevel.Warning, Message = "There are no platform admins and none are configured (Access:PlatformAdmins), so nobody can create a food drive.")]
    public static partial void NoPlatformAdmins(ILogger logger);

    [LoggerMessage(Level = LogLevel.Information, Message = "Added the first platform admins, from Access:PlatformAdmins.")]
    public static partial void AddedFirstPlatformAdmins(ILogger logger);

    [LoggerMessage(Level = LogLevel.Information, Message = "The database is up to date.")]
    public static partial void DatabaseUpToDate(ILogger logger);

    [LoggerMessage(Level = LogLevel.Critical, Message = "The database migrations failed.")]
    public static partial void MigrationFailed(ILogger logger, Exception exception);
}
