using Npgsql;

namespace FoodDriveHQ.Tests;

/// <summary>
/// The two database users (0018 D2). The app's owns nothing and can't change the schema, so
/// Postgres always applies row-level security to it. Checked against every table there is, so a
/// new module's migration that forgets a grant, or grants too much, fails here. That the app
/// really connects as its own user is checked on the real stack (.github/scripts/smoke-test.sh).
/// </summary>
public sealed class DatabaseUsersTests(RunningApp running)
{
    private const string ModuleRelations =
        "pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname !~ '^pg_' AND n.nspname NOT IN ('information_schema', 'public')";

    private static CancellationToken Cancel => TestContext.Current.CancellationToken;

    [Theory]
    [InlineData("fooddrivehq_app")]
    [InlineData("fooddrivehq_migrator")]
    public async Task NeitherUserHasSpecialPowersOrBelongsToAnotherRole(string user)
    {
        Assert.Equal(["false"], await QueryAsync(running.ConnectionString,
            $"SELECT (rolsuper OR rolcreaterole OR rolcreatedb OR rolreplication OR rolbypassrls)::text FROM pg_roles WHERE rolname = '{user}'"));
        Assert.Empty(await QueryAsync(running.ConnectionString,
            $"SELECT roleid::regrole::text FROM pg_auth_members WHERE member = '{user}'::regrole"));
    }

    [Fact]
    public async Task TheAppsUserOwnsNothing()
    {
        // pg_shdepend lists what every role owns, of any kind, in every database on the server.
        Assert.Empty(await QueryAsync(running.ConnectionString,
            "SELECT classid::regclass::text || ' ' || objid FROM pg_shdepend WHERE deptype = 'o' AND refobjid = 'fooddrivehq_app'::regrole"));
    }

    [Fact]
    public async Task TheMigrationUserOwnsEveryModuleSchemaAndWhatIsInIt()
    {
        Assert.Empty(await QueryAsync(running.ConnectionString,
            $"SELECT c.oid::regclass::text FROM {ModuleRelations} AND (c.relowner <> 'fooddrivehq_migrator'::regrole OR n.nspowner <> 'fooddrivehq_migrator'::regrole)"));
    }

    [Fact]
    public async Task TheAppsUserMayReadAndWriteEveryTableButTheMigrationsHistoryAndNoMore()
    {
        var wrong = await QueryAsync(running.ConnectionString, $"""
            SELECT c.oid::regclass::text || ' ' || p.name
            FROM (VALUES ('SELECT', true), ('INSERT', true), ('UPDATE', true), ('DELETE', true),
                         ('TRUNCATE', false), ('REFERENCES', false), ('TRIGGER', false)) AS p (name, wanted),
                 {ModuleRelations} AND c.relkind IN ('r', 'p')
              AND has_table_privilege('fooddrivehq_app', c.oid, p.name) <> (p.wanted AND c.relname <> '__ef_migrations_history')
            """);

        Assert.Empty(wrong);
    }

    [Fact]
    public async Task TheAppsUserMayUseEverySequenceButNotSetIt()
    {
        // Identity columns' sequences (deptype 'i') need no grant: inserting the row is enough.
        var wrong = await QueryAsync(running.ConnectionString, $"""
            SELECT c.oid::regclass::text FROM {ModuleRelations} AND c.relkind = 'S'
              AND (has_sequence_privilege('fooddrivehq_app', c.oid, 'UPDATE')
                   OR (NOT has_sequence_privilege('fooddrivehq_app', c.oid, 'USAGE')
                       AND NOT EXISTS (SELECT FROM pg_depend d WHERE d.classid = 'pg_class'::regclass AND d.objid = c.oid AND d.deptype = 'i')))
            """);

        Assert.Empty(wrong);
    }

    [Fact]
    public async Task EveryTableOfAFoodDrivesRowsIsUnderRowLevelSecurity()
    {
        // 0024 D5. users is the one exception: it is read across food drives (0024 D2).
        var unprotected = await QueryAsync(running.ConnectionString, $"""
            SELECT c.oid::regclass::text FROM {ModuleRelations} AND c.relkind IN ('r', 'p')
              AND EXISTS (SELECT FROM pg_attribute a WHERE a.attrelid = c.oid AND a.attname = 'food_drive_id' AND NOT a.attisdropped)
              AND NOT (c.relrowsecurity AND EXISTS (SELECT FROM pg_policy p WHERE p.polrelid = c.oid))
            """);

        Assert.Equal(["fooddrives.users"], unprotected);
    }

    [Theory]
    [InlineData("CREATE SCHEMA mine")]
    [InlineData("CREATE TABLE signin.mine (id int)")]
    [InlineData("CREATE TABLE public.mine (id int)")]
    [InlineData("CREATE TEMPORARY TABLE mine (id int)")]
    [InlineData("ALTER TABLE signin.codes ADD COLUMN mine int")]
    [InlineData("ALTER TABLE signin.codes DISABLE ROW LEVEL SECURITY")]
    [InlineData("ALTER TABLE fooddrives.assignments DISABLE ROW LEVEL SECURITY")]
    [InlineData("DROP POLICY food_drive_isolation ON fooddrives.assignments")]
    [InlineData("DROP TABLE messaging.messages")]
    [InlineData("TRUNCATE messaging.messages")]
    [InlineData("SELECT * FROM signin.__ef_migrations_history")]
    [InlineData("SET ROLE fooddrivehq_migrator")]
    public async Task PostgresRefusesTheAppsUserAnythingElse(string sql)
    {
        var failure = await Assert.ThrowsAsync<PostgresException>(() => QueryAsync(running.AppConnectionString, sql));

        Assert.Equal(PostgresErrorCodes.InsufficientPrivilege, failure.SqlState);
    }

    private static async Task<List<string>> QueryAsync(string connectionString, string sql)
    {
        // Rolled back, so if Postgres ever allowed one of the statements above, nothing would stay.
        await using var connection = new NpgsqlConnection(connectionString);
        await connection.OpenAsync(Cancel);
        await using var transaction = await connection.BeginTransactionAsync(Cancel);
        await using var command = new NpgsqlCommand(sql, connection, transaction);
        await using var reader = await command.ExecuteReaderAsync(Cancel);
        var values = new List<string>();
        while (await reader.ReadAsync(Cancel))
        {
            values.Add(reader.GetString(0));
        }

        return values;
    }
}
