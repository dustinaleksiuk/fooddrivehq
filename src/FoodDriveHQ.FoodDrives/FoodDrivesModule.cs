using System.Data.Common;
using FoodDriveHQ.FoodDrives.Data;
using FoodDriveHQ.FoodDrives.Operations;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Npgsql;
using Npgsql.EntityFrameworkCore.PostgreSQL.Infrastructure;

namespace FoodDriveHQ.FoodDrives;

/// <summary>The FoodDrives module's public entry points for the app's startup (0016 D4, 0024).</summary>
public static class FoodDrivesModule
{
    /// <summary>
    /// Registers the module's <c>DbContext</c> and its operations (one per spec action, 0016 D6).
    /// The context uses the request's shared <see cref="NpgsqlConnection"/>, which the app
    /// registers as a scoped service (0016 D3, D8).
    /// </summary>
    public static IServiceCollection AddFoodDrivesModule(this IServiceCollection services)
    {
        services.AddDbContext<FoodDrivesDbContext>((provider, options) =>
            Configure(options, provider.GetRequiredService<NpgsqlConnection>()));
        services.AddScoped<Requests>();

        // Registered by hand: the operations' constructors are internal (0016 D6: no scanning).
        services.AddScoped(p => new CreateFoodDrive(Db(p), Requests(p)));
        services.AddScoped(p => new Assign(Db(p), Requests(p)));
        services.AddScoped(p => new Unassign(Db(p), Requests(p)));
        services.AddScoped(p => new RemoveUser(Db(p), Requests(p)));
        services.AddScoped(p => new SetStaffActive(Db(p), Requests(p)));
        services.AddScoped(p => new StartEvent(Requests(p)));
        services.AddScoped(p => new EnterOffSeason(Requests(p)));
        services.AddScoped(p => new ViewStats(Requests(p)));
        services.AddScoped(p => new UseCallCentre(Requests(p)));
        services.AddScoped(p => new ViewFoodDrives(Db(p), Requests(p)));
        services.AddScoped(p => new ViewPeople(Db(p), Requests(p)));
        services.AddScoped(p => new CheckInvited(Db(p)));
        services.AddScoped(p => new AddFirstPlatformAdmins(Db(p)));
        services.AddScoped(p => new ViewOwnRoles(Requests(p)));

        return services;

        static FoodDrivesDbContext Db(IServiceProvider provider) => provider.GetRequiredService<FoodDrivesDbContext>();
        static Requests Requests(IServiceProvider provider) => provider.GetRequiredService<Requests>();
    }

    /// <summary>
    /// Brings the <c>fooddrives</c> schema up to date. Only the <c>--migrate</c> deploy step calls
    /// this, connected as the migration user (0018); the app never does.
    /// </summary>
    public static async Task MigrateFoodDrivesDatabaseAsync(this IServiceProvider services, CancellationToken cancellationToken = default)
    {
        var scope = services.CreateAsyncScope();
        await using (scope.ConfigureAwait(false))
        {
            var db = scope.ServiceProvider.GetRequiredService<FoodDrivesDbContext>();
            await db.Database.MigrateAsync(cancellationToken).ConfigureAwait(false);
        }
    }

    internal static DbContextOptionsBuilder Configure(DbContextOptionsBuilder options, DbConnection connection) =>
        options.UseNpgsql(connection, Npgsql);

    internal static DbContextOptionsBuilder<FoodDrivesDbContext> Configure(
        DbContextOptionsBuilder<FoodDrivesDbContext> options, string connectionString) =>
        options.UseNpgsql(connectionString, Npgsql);

    // The migrations history lives in the module's own schema (0016 D8).
    private static void Npgsql(NpgsqlDbContextOptionsBuilder npgsql) =>
        npgsql.MigrationsHistoryTable(FoodDrivesDbContext.MigrationsHistoryTable, FoodDrivesDbContext.Schema);
}
