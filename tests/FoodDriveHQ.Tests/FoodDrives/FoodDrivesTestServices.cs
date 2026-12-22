using FoodDriveHQ.FoodDrives;
using FoodDriveHQ.FoodDrives.Data;
using Microsoft.EntityFrameworkCore;
using Npgsql;

namespace FoodDriveHQ.Tests.FoodDrives;

/// <summary>The FoodDrives module wired as the app wires it, against its own database on the test
/// Postgres. It needs no fakes: it reads no clock and calls nothing outside.</summary>
internal sealed class FoodDrivesTestServices : IAsyncDisposable
{
    private FoodDrivesTestServices(NpgsqlDataSource dataSource, NpgsqlDataSource appDataSource, ServiceProvider services)
    {
        DataSource = dataSource;
        AppDataSource = appDataSource;
        Services = services;
    }

    /// <summary>The tests' own view of the database, as its owner, whom row-level security doesn't hide rows from.</summary>
    public NpgsqlDataSource DataSource { get; }

    /// <summary>How the module under test connects: as the app's own user (0018 D2).</summary>
    public NpgsqlDataSource AppDataSource { get; }

    public ServiceProvider Services { get; }

    /// <summary>Creates (or recreates) the database <paramref name="name"/> and migrates it.</summary>
    public static async Task<FoodDrivesTestServices> CreateAsync(RunningApp running, string name, CancellationToken cancellationToken)
    {
        var database = await TestDatabases.RecreateAsync(running, name, cancellationToken);
        await using (var db = new FoodDrivesDbContext(FoodDrivesModule.Configure(
            new DbContextOptionsBuilder<FoodDrivesDbContext>(), TestDatabases.Unpooled(database.Owner)).Options))
        {
            await db.Database.MigrateAsync(cancellationToken);
        }

        var appDataSource = NpgsqlDataSource.Create(database.App);
        var services = new ServiceCollection()
            .AddScoped(_ => appDataSource.CreateConnection())
            .AddFoodDrivesModule()
            .BuildServiceProvider(new ServiceProviderOptions { ValidateOnBuild = true, ValidateScopes = true });
        return new FoodDrivesTestServices(NpgsqlDataSource.Create(database.Owner), appDataSource, services);
    }

    /// <summary>Empties the tables and starts with these platform admins (the spec's <c>init</c>).</summary>
    public async Task ResetAsync(IEnumerable<string> platformAdmins, CancellationToken cancellationToken)
    {
        await using var command = DataSource.CreateCommand("""
            TRUNCATE fooddrives.assignments, fooddrives.platform_admins, fooddrives.users, fooddrives.food_drives RESTART IDENTITY;
            """);
        await command.ExecuteNonQueryAsync(cancellationToken);
        await using var seed = DataSource.CreateCommand("""
            WITH added AS (INSERT INTO fooddrives.users (email) SELECT unnest($1::text[]) RETURNING id)
            INSERT INTO fooddrives.platform_admins (user_id) SELECT id FROM added
            """);
        seed.Parameters.Add(new NpgsqlParameter { Value = platformAdmins.ToArray() });
        await seed.ExecuteNonQueryAsync(cancellationToken);
    }

    /// <summary>Runs one operation in a scope of its own, as a web request would.</summary>
    public async Task<T> RunAsync<TOperation, T>(Func<TOperation, Task<T>> run)
        where TOperation : notnull
    {
        await using var scope = Services.CreateAsyncScope();
        return await run(scope.ServiceProvider.GetRequiredService<TOperation>());
    }

    public async ValueTask DisposeAsync()
    {
        await Services.DisposeAsync();
        await AppDataSource.DisposeAsync();
        await DataSource.DisposeAsync();
    }
}
