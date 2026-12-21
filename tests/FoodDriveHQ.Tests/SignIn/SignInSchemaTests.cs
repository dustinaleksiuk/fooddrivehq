using FoodDriveHQ.SignIn.Data;
using Microsoft.EntityFrameworkCore;
using Npgsql;

namespace FoodDriveHQ.Tests.SignIn;

public class SignInSchemaTests(RunningApp running)
{
    [Fact]
    public void TheMigrationsMatchTheModel()
    {
        // Fails when the model changes without a migration (`dotnet ef migrations add`).
        using var db = new DesignTimeSignInDbContextFactory().CreateDbContext([]);

        Assert.False(db.Database.HasPendingModelChanges());
    }

    [Fact]
    public async Task TheMigrationsCreateTheSignInTablesInTheirOwnSchema()
    {
        var tables = await QueryStringsAsync(
            "SELECT table_name FROM information_schema.tables WHERE table_schema = 'signin' ORDER BY table_name");

        Assert.Equal(["__ef_migrations_history", "code_requests", "codes", "data_protection_keys", "sessions"], tables);
    }

    [Fact]
    public async Task AnEmailHasAtMostOneWaitingCode()
    {
        // 0017 D3, spec invariant oneWaitingCodePerEmail, enforced by the database (0013 D6).
        const string Email = "one-waiting@example.org";
        await ExecuteAsync(InsertCode(Email, "Used"));
        await ExecuteAsync(InsertCode(Email, "Cancelled"));
        await ExecuteAsync(InsertCode(Email, "Waiting"));

        var failure = await Assert.ThrowsAsync<PostgresException>(() => ExecuteAsync(InsertCode(Email, "Waiting")));

        Assert.Equal(PostgresErrorCodes.UniqueViolation, failure.SqlState);
        Assert.Equal("ux_codes_one_waiting_per_email", failure.ConstraintName);
    }

    [Theory]
    [InlineData("INSERT INTO signin.codes (email, digits, issued_at, tries, status) VALUES ('Upper@example.org', '123456', now(), 0, 'Used')", "ck_codes_email_lower_case")]
    [InlineData("INSERT INTO signin.codes (email, digits, issued_at, tries, status) VALUES ('a@example.org', '12345', now(), 0, 'Used')", "ck_codes_digits")]
    [InlineData("INSERT INTO signin.codes (email, digits, issued_at, tries, status) VALUES ('a@example.org', '123456', now(), -1, 'Used')", "ck_codes_tries")]
    [InlineData("INSERT INTO signin.codes (email, digits, issued_at, tries, status) VALUES ('a@example.org', '123456', now(), 0, 'Expired')", "ck_codes_status")]
    [InlineData("INSERT INTO signin.code_requests (email, requested_at) VALUES ('Upper@example.org', now())", "ck_code_requests_email_lower_case")]
    [InlineData("INSERT INTO signin.sessions (token_hash, email, created_at, last_used_at) VALUES ('\\x00'::bytea, 'a@example.org', now(), now())", "ck_sessions_token_hash_length")]
    [InlineData("INSERT INTO signin.sessions (token_hash, email, created_at, last_used_at) VALUES (sha256('t'), 'Upper@example.org', now(), now())", "ck_sessions_email_lower_case")]
    public async Task TheDatabaseRefusesMalformedRows(string sql, string constraint)
    {
        var failure = await Assert.ThrowsAsync<PostgresException>(() => ExecuteAsync(sql));

        Assert.Equal(PostgresErrorCodes.CheckViolation, failure.SqlState);
        Assert.Equal(constraint, failure.ConstraintName);
    }

    private static string InsertCode(string email, string status) =>
        $"INSERT INTO signin.codes (email, digits, issued_at, tries, status) VALUES ('{email}', '123456', now(), 0, '{status}')";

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
