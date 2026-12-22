using FoodDriveHQ.FoodDrives;
using FoodDriveHQ.Messaging;
using FoodDriveHQ.SignIn;
using Npgsql;

namespace FoodDriveHQ.Web;

/// <summary>
/// The deploy step that brings the database up to date (0018): the app's image started with
/// <c>--migrate</c> applies every module's migrations in order and exits, 0 on success. It
/// connects as the migration user, which owns the schemas; the app itself never migrates.
/// </summary>
internal static class DatabaseMigrator
{
    public const string Argument = "--migrate";

    public static bool IsRequested(string[] args) => args.Contains(Argument);

    public static async Task<int> RunAsync()
    {
        // A host for its configuration and logging only: never started, so nothing else runs.
        var builder = Host.CreateApplicationBuilder();
        builder.AddNpgsqlDataSource("fooddrivehq");
        builder.Services.AddScoped(provider => provider.GetRequiredService<NpgsqlDataSource>().CreateConnection());
        builder.Services.AddFoodDrivesModule();
        builder.Services.AddSignInModule(builder.Configuration);
        builder.Services.AddMessagingModule(builder.Configuration);

        // Disposing the host also flushes the console log before the process exits.
        using var host = builder.Build();
        var logger = host.Services.GetRequiredService<ILoggerFactory>().CreateLogger(typeof(DatabaseMigrator));
        try
        {
            await host.Services.MigrateFoodDrivesDatabaseAsync().ConfigureAwait(false);
            await host.Services.MigrateSignInDatabaseAsync().ConfigureAwait(false);
            await host.Services.MigrateMessagingDatabaseAsync().ConfigureAwait(false);
        }
#pragma warning disable CA1031 // Whatever went wrong, the deploy step reports it and fails.
        catch (Exception exception)
#pragma warning restore CA1031
        {
            Log.MigrationFailed(logger, exception);
            return 1;
        }

        Log.DatabaseUpToDate(logger);
        return 0;
    }
}
