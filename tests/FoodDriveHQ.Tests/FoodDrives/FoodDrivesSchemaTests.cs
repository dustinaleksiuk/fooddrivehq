using FoodDriveHQ.FoodDrives.Data;
using Microsoft.EntityFrameworkCore;
using Npgsql;

namespace FoodDriveHQ.Tests.FoodDrives;

/// <summary>What Postgres itself enforces: row-level security (0024 D5) and the constraints (0013 D6).</summary>
public sealed class FoodDrivesSchemaTests(RunningApp running) : IAsyncLifetime
{
    private const string TwoFoodDrives = """
        INSERT INTO fooddrives.food_drives (name, slug, phase) VALUES ('North', 'north', 'OffSeason'), ('South', 'south', 'OffSeason');
        INSERT INTO fooddrives.users (email, food_drive_id) VALUES ('n@example.org', 1), ('s@example.org', 2);
        INSERT INTO fooddrives.assignments (user_id, food_drive_id, role) VALUES (1, 1, 'FoodDriveAdmin'), (2, 2, 'FoodDriveAdmin');
        """;

    private FoodDrivesTestServices app = null!;

    private static CancellationToken Cancel => TestContext.Current.CancellationToken;

    public async ValueTask InitializeAsync()
    {
        app = await FoodDrivesTestServices.CreateAsync(running, "fooddrives_schema_" + Guid.NewGuid().ToString("N"), Cancel);
        await ExecuteAsync(app.DataSource, null, TwoFoodDrives);
    }

    public ValueTask DisposeAsync() => app.DisposeAsync();

    [Fact]
    public void TheMigrationsMatchTheModel()
    {
        // Fails when the model changes without a migration (`dotnet ef migrations add`).
        using var db = new DesignTimeFoodDrivesDbContextFactory().CreateDbContext([]);

        Assert.False(db.Database.HasPendingModelChanges());
    }

    [Theory]
    [InlineData("1", 1)]
    [InlineData("2", 1)]
    [InlineData("3", 0)]
    [InlineData("", 0)]
    [InlineData(null, 0)]
    public async Task TheAppSeesOnlyTheRowsOfTheFoodDriveItSet(string? foodDrive, long rows)
    {
        Assert.Equal(rows, await CountAsync(foodDrive, "SELECT count(*) FROM fooddrives.assignments"));
        // Nor by asking for the other one's by name.
        Assert.Equal(foodDrive == "2" ? 1 : 0, await CountAsync(foodDrive, "SELECT count(*) FROM fooddrives.assignments WHERE food_drive_id = 2"));
    }

    [Theory]
    [InlineData("1")]
    [InlineData(null)]
    public async Task TheAppCannotAddARowToAnotherFoodDrive(string? foodDrive)
    {
        var failure = await Assert.ThrowsAsync<PostgresException>(() => ExecuteAsync(app.AppDataSource, foodDrive,
            "INSERT INTO fooddrives.assignments (user_id, food_drive_id, role) VALUES (2, 2, 'FoodDriveViewer')"));

        Assert.Equal(PostgresErrorCodes.InsufficientPrivilege, failure.SqlState);
    }

    [Fact]
    public async Task TheAppCannotMoveARowToAnotherFoodDrive()
    {
        var failure = await Assert.ThrowsAsync<PostgresException>(() => ExecuteAsync(app.AppDataSource, "1",
            "UPDATE fooddrives.assignments SET food_drive_id = 2"));

        Assert.Equal(PostgresErrorCodes.InsufficientPrivilege, failure.SqlState);
    }

    [Theory]
    [InlineData("UPDATE fooddrives.assignments SET role = 'FoodDriveViewer' WHERE food_drive_id = 2")]
    [InlineData("DELETE FROM fooddrives.assignments WHERE food_drive_id = 2")]
    public async Task TheAppCannotChangeAnotherFoodDrivesRows(string sql)
    {
        Assert.Equal(0, await ExecuteAsync(app.AppDataSource, "1", sql));
        Assert.Equal(0, await ExecuteAsync(app.AppDataSource, null, sql));
    }

    [Theory]
    [InlineData("INSERT INTO fooddrives.assignments (user_id, food_drive_id, role) VALUES (1, 2, 'FoodDriveViewer')", "fk_assignments_user_in_food_drive")]
    [InlineData("UPDATE fooddrives.users SET food_drive_id = 2 WHERE id = 1", "fk_assignments_user_in_food_drive")]
    [InlineData("UPDATE fooddrives.users SET food_drive_id = NULL WHERE id = 1", "fk_assignments_user_in_food_drive")]
    [InlineData("DELETE FROM fooddrives.users WHERE id = 1", "fk_assignments_user_in_food_drive")]
    [InlineData("INSERT INTO fooddrives.platform_admins (user_id) VALUES (99)", "fk_platform_admins_user")]
    [InlineData("INSERT INTO fooddrives.assignments (user_id, food_drive_id, role) VALUES (1, 1, 'FoodDriveAdmin')", "ux_assignments_user_role")]
    [InlineData("INSERT INTO fooddrives.users (email) VALUES ('n@example.org')", "ux_users_email")]
    [InlineData("INSERT INTO fooddrives.food_drives (name, slug, phase) VALUES ('Other', 'north', 'OffSeason')", "ux_food_drives_slug")]
    [InlineData("INSERT INTO fooddrives.users (email) VALUES ('Upper@example.org')", "ck_users_email_lower_case")]
    [InlineData("INSERT INTO fooddrives.food_drives (name, slug, phase) VALUES (' ', 'x', 'OffSeason')", "ck_food_drives_name")]
    [InlineData("INSERT INTO fooddrives.food_drives (name, slug, phase) VALUES ('X', 'Not a slug', 'OffSeason')", "ck_food_drives_slug")]
    [InlineData("INSERT INTO fooddrives.food_drives (name, slug, phase) VALUES ('X', 'x', 'InEvent')", "ck_food_drives_phase")]
    [InlineData("INSERT INTO fooddrives.assignments (user_id, food_drive_id, role) VALUES (1, 1, 'PlatformAdmin')", "ck_assignments_role")]
    [InlineData("INSERT INTO fooddrives.assignments (user_id, food_drive_id, role) VALUES (1, 1, 'Staff')", "ck_assignments_staff_active")]
    [InlineData("UPDATE fooddrives.assignments SET staff_active = true", "ck_assignments_staff_active")]
    public async Task TheDatabaseRefusesRowsThatBreakARule(string sql, string constraint)
    {
        // As the owner, so the constraint answers and not row-level security.
        var failure = await Assert.ThrowsAsync<PostgresException>(() => ExecuteAsync(app.DataSource, null, sql));

        Assert.Equal(constraint, failure.ConstraintName);
    }

    private async Task<long> CountAsync(string? foodDrive, string sql)
    {
        await using var connection = await app.AppDataSource.OpenConnectionAsync(Cancel);
        await using var transaction = await connection.BeginTransactionAsync(Cancel);
        await SetAsync(connection, foodDrive);
        await using var command = new NpgsqlCommand(sql, connection);
        return (long)(await command.ExecuteScalarAsync(Cancel))!;
    }

    private static async Task<int> ExecuteAsync(NpgsqlDataSource source, string? foodDrive, string sql)
    {
        await using var connection = await source.OpenConnectionAsync(Cancel);
        await using var transaction = await connection.BeginTransactionAsync(Cancel);
        await SetAsync(connection, foodDrive);
        await using var command = new NpgsqlCommand(sql, connection);
        var rows = await command.ExecuteNonQueryAsync(Cancel);
        await transaction.CommitAsync(Cancel);
        return rows;
    }

    private static async Task SetAsync(NpgsqlConnection connection, string? foodDrive)
    {
        if (foodDrive is not null)
        {
            await using var set = new NpgsqlCommand("SELECT set_config('app.food_drive_id', $1, true)", connection);
            set.Parameters.Add(new NpgsqlParameter { Value = foodDrive });
            await set.ExecuteNonQueryAsync(Cancel);
        }
    }
}
