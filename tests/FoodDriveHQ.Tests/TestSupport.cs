using Npgsql;

namespace FoodDriveHQ.Tests;

/// <summary>A clock the test moves by hand. Modules read time only through <see cref="TimeProvider"/> (0013 D4).</summary>
internal sealed class ManualTime(DateTimeOffset start) : TimeProvider
{
    public DateTimeOffset Now { get; set; } = start;

    public override DateTimeOffset GetUtcNow() => Now;
}

/// <summary>Databases of their own on the test Postgres, so test classes can run side by side.</summary>
internal static class TestDatabases
{
    /// <summary>Drops and creates the database <paramref name="name"/>; returns its connection string.</summary>
    public static async Task<string> RecreateAsync(string serverConnectionString, string name, CancellationToken cancellationToken)
    {
        await using (var admin = new NpgsqlConnection(new NpgsqlConnectionStringBuilder(serverConnectionString) { Pooling = false }.ConnectionString))
        {
            await admin.OpenAsync(cancellationToken);
            await using var drop = new NpgsqlCommand($"DROP DATABASE IF EXISTS {name} WITH (FORCE)", admin);
            await drop.ExecuteNonQueryAsync(cancellationToken);
            await using var create = new NpgsqlCommand($"CREATE DATABASE {name}", admin);
            await create.ExecuteNonQueryAsync(cancellationToken);
        }

        return new NpgsqlConnectionStringBuilder(serverConnectionString) { Database = name }.ConnectionString;
    }

    /// <summary>Unpooled, so no idle connection outlives a later DROP DATABASE ... WITH (FORCE).</summary>
    public static string Unpooled(string connectionString) =>
        new NpgsqlConnectionStringBuilder(connectionString) { Pooling = false }.ConnectionString;
}
