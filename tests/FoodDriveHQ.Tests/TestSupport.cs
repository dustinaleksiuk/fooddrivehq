using Npgsql;

namespace FoodDriveHQ.Tests;

/// <summary>A clock the test moves by hand. Modules read time only through <see cref="TimeProvider"/> (0013 D4).</summary>
internal sealed class ManualTime(DateTimeOffset start) : TimeProvider
{
    public DateTimeOffset Now { get; set; } = start;

    public override DateTimeOffset GetUtcNow() => Now;
}

/// <summary>A test database's connection strings: the owner's (the migration user) and the app's own user's (0018 D2).</summary>
internal sealed record TestDatabase(string Owner, string App);

/// <summary>Databases of their own on the test Postgres, so test classes can run side by side.</summary>
internal static class TestDatabases
{
    /// <summary>Drops and creates the empty database <paramref name="name"/>, ready for the
    /// migration user to migrate, as on the server.</summary>
    public static async Task<TestDatabase> RecreateAsync(RunningApp running, string name, CancellationToken cancellationToken)
    {
        await using (var admin = new NpgsqlConnection(new NpgsqlConnectionStringBuilder(running.ConnectionString) { Pooling = false }.ConnectionString))
        {
            await admin.OpenAsync(cancellationToken);
            await using var drop = new NpgsqlCommand($"DROP DATABASE IF EXISTS {name} WITH (FORCE)", admin);
            await drop.ExecuteNonQueryAsync(cancellationToken);
            await using var create = new NpgsqlCommand($"CREATE DATABASE {name} OWNER fooddrivehq_migrator", admin);
            await create.ExecuteNonQueryAsync(cancellationToken);

            // Commits don't wait for the disk. It changes nothing a test can see: only a crash of
            // the server itself could lose a commit, and this database is thrown away.
            await using var async = new NpgsqlCommand($"ALTER DATABASE {name} SET synchronous_commit = off", admin);
            await async.ExecuteNonQueryAsync(cancellationToken);
        }

        return new TestDatabase(In(running.MigratorConnectionString), In(running.AppConnectionString));

        string In(string connectionString) =>
            new NpgsqlConnectionStringBuilder(connectionString) { Database = name }.ConnectionString;
    }

    /// <summary>Unpooled, so no idle connection outlives a later DROP DATABASE ... WITH (FORCE).</summary>
    public static string Unpooled(string connectionString) =>
        new NpgsqlConnectionStringBuilder(connectionString) { Pooling = false }.ConnectionString;
}
