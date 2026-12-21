using FoodDriveHQ.Messaging.Data;
using Microsoft.EntityFrameworkCore;
using Npgsql;

namespace FoodDriveHQ.Tests.Messaging;

public class MessagingSchemaTests(RunningApp running)
{
    [Fact]
    public void TheMigrationsMatchTheModel()
    {
        // Fails when the model changes without a migration (`dotnet ef migrations add`).
        using var db = new DesignTimeMessagingDbContextFactory().CreateDbContext([]);

        Assert.False(db.Database.HasPendingModelChanges());
    }

    [Fact]
    public async Task TheMigrationsCreateTheMessagingTablesInTheirOwnSchema()
    {
        var tables = await QueryStringsAsync(
            "SELECT table_name FROM information_schema.tables WHERE table_schema = 'messaging' ORDER BY table_name");
        var sequences = await QueryStringsAsync(
            "SELECT sequence_name FROM information_schema.sequences WHERE sequence_schema = 'messaging' ORDER BY sequence_name");

        Assert.Equal(["__ef_migrations_history", "messages"], tables);
        Assert.Contains("lease_tokens", sequences);
    }

    [Fact]
    public async Task TwoMessagesNeverShareALeaseToken()
    {
        // Spec invariant oneHolderPerLease, enforced by the database (0013 D6).
        await ExecuteAsync(Insert("'InFlight'", leaseToken: "990001"));

        var failure = await Assert.ThrowsAsync<PostgresException>(() => ExecuteAsync(Insert("'InFlight'", leaseToken: "990001")));

        Assert.Equal(PostgresErrorCodes.UniqueViolation, failure.SqlState);
        Assert.Equal("ux_messages_lease_token", failure.ConstraintName);
    }

    [Theory]
    [InlineData("'Unknown'", "0", null, "ck_messages_status")]
    [InlineData("'Pending'", "-1", null, "ck_messages_attempts")]
    [InlineData("'Sent'", "0", null, "ck_messages_sent_after_an_attempt")]
    [InlineData("'InFlight'", "1", null, "ck_messages_lease_while_in_flight")]
    [InlineData("'Pending'", "1", "990002", "ck_messages_lease_while_in_flight")]
    public async Task TheDatabaseRefusesMalformedRows(string status, string attempts, string? leaseToken, string constraint)
    {
        var failure = await Assert.ThrowsAsync<PostgresException>(() => ExecuteAsync(Insert(status, attempts, leaseToken)));

        Assert.Equal(PostgresErrorCodes.CheckViolation, failure.SqlState);
        Assert.Equal(constraint, failure.ConstraintName);
    }

    // A lease token comes with a lease end, so the only way to break ck_messages_lease_while_in_flight
    // with a token is the status; and InFlight without a token breaks it the other way.
    private static string Insert(string status, string attempts = "1", string? leaseToken = null) =>
        "INSERT INTO messaging.messages (kind, to_address, subject, body, requested_at, status, attempts, lease_token, lease_until, not_before) " +
        $"VALUES ('Test', 'a@example.org', 's', 'b', now(), {status}, {attempts}, {leaseToken ?? "NULL"}, " +
        $"{(leaseToken is null ? "NULL" : "now()")}, now())";

    private async Task ExecuteAsync(string sql)
    {
        await using var connection = new NpgsqlConnection(running.ConnectionString);
        await connection.OpenAsync(TestContext.Current.CancellationToken);
        await using var command = new NpgsqlCommand(sql, connection);
        await command.ExecuteNonQueryAsync(TestContext.Current.CancellationToken);
    }

    private async Task<List<string>> QueryStringsAsync(string sql)
    {
        await using var connection = new NpgsqlConnection(running.ConnectionString);
        await connection.OpenAsync(TestContext.Current.CancellationToken);
        await using var command = new NpgsqlCommand(sql, connection);
        await using var reader = await command.ExecuteReaderAsync(TestContext.Current.CancellationToken);
        var values = new List<string>();
        while (await reader.ReadAsync(TestContext.Current.CancellationToken))
        {
            values.Add(reader.GetString(0));
        }

        return values;
    }
}
