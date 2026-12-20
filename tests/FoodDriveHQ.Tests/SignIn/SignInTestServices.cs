using FoodDriveHQ.SignIn;
using FoodDriveHQ.SignIn.Data;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using Npgsql;

namespace FoodDriveHQ.Tests.SignIn;

/// <summary>A clock the test moves by hand. The module reads time only through <see cref="TimeProvider"/> (0013 D4).</summary>
internal sealed class ManualTime(DateTimeOffset start) : TimeProvider
{
    public DateTimeOffset Now { get; set; } = start;

    public override DateTimeOffset GetUtcNow() => Now;
}

/// <summary>Who is invited, set by the test: Access's answer, which the spec models as <c>invited</c>.</summary>
internal sealed class FakeInvitedEmails : IInvitedEmails
{
    public HashSet<string> Emails { get; } = [];

    public Task<bool> IsInvitedAsync(string email, CancellationToken cancellationToken) =>
        Task.FromResult(Emails.Contains(email));
}

/// <summary>Records the code emails queued: the spec's <c>outbox</c> (0013 D4).</summary>
internal sealed class FakeCodeOutbox : ISignInCodeOutbox
{
    public List<SignInCodeEmail> Queued { get; } = [];

    public Task EnqueueAsync(SignInCodeEmail email, CancellationToken cancellationToken)
    {
        Queued.Add(email);
        return Task.CompletedTask;
    }
}

/// <summary>Issues 100000, 100001, ... so no two codes share digits and 999999 matches none.</summary>
internal sealed class SequentialCodeGenerator : ICodeGenerator
{
    public const string NeverIssued = "999999";

    public int Next { get; set; } = 100_000;

    public string NewDigits() => (Next++).ToString(System.Globalization.CultureInfo.InvariantCulture);
}

/// <summary>
/// The sign-in module wired as the app wires it, against its own database on the test
/// Postgres, with the fakes above in place of time, invitations, the outbox and the digits.
/// </summary>
internal sealed class SignInTestServices : IAsyncDisposable
{
    public static readonly DateTimeOffset Start = new(2027, 9, 1, 0, 0, 0, TimeSpan.Zero);

    private SignInTestServices(NpgsqlDataSource dataSource, ServiceProvider services, ManualTime time,
        FakeInvitedEmails invited, FakeCodeOutbox outbox, SequentialCodeGenerator codes)
    {
        DataSource = dataSource;
        Services = services;
        Time = time;
        Invited = invited;
        Outbox = outbox;
        Codes = codes;
    }

    public NpgsqlDataSource DataSource { get; }

    public ServiceProvider Services { get; }

    public ManualTime Time { get; }

    public FakeInvitedEmails Invited { get; }

    public FakeCodeOutbox Outbox { get; }

    public SequentialCodeGenerator Codes { get; }

    /// <summary>Creates (or recreates) the database <paramref name="name"/> and migrates it.</summary>
    public static async Task<SignInTestServices> CreateAsync(
        string serverConnectionString, string name, IDictionary<string, string?> settings, CancellationToken cancellationToken)
    {
        await using (var admin = new NpgsqlConnection(new NpgsqlConnectionStringBuilder(serverConnectionString) { Pooling = false }.ConnectionString))
        {
            await admin.OpenAsync(cancellationToken);
            await using var drop = new NpgsqlCommand($"DROP DATABASE IF EXISTS {name} WITH (FORCE)", admin);
            await drop.ExecuteNonQueryAsync(cancellationToken);
            await using var create = new NpgsqlCommand($"CREATE DATABASE {name}", admin);
            await create.ExecuteNonQueryAsync(cancellationToken);
        }

        var connectionString = new NpgsqlConnectionStringBuilder(serverConnectionString) { Database = name }.ConnectionString;

        // Unpooled, so no idle connection outlives a later DROP DATABASE ... WITH (FORCE).
        var migrationConnection = new NpgsqlConnectionStringBuilder(connectionString) { Pooling = false }.ConnectionString;
        await using (var db = new SignInDbContext(SignInModule.Configure(new DbContextOptionsBuilder<SignInDbContext>(), migrationConnection).Options))
        {
            await db.Database.MigrateAsync(cancellationToken);
        }

        var dataSource = NpgsqlDataSource.Create(connectionString);
        var time = new ManualTime(Start);
        var invited = new FakeInvitedEmails();
        var outbox = new FakeCodeOutbox();
        var codes = new SequentialCodeGenerator();
        var configuration = new ConfigurationBuilder().AddInMemoryCollection(settings).Build();
        var services = new ServiceCollection()
            .AddSingleton<TimeProvider>(time)
            .AddSingleton<ICodeGenerator>(codes)
            .AddSingleton<IInvitedEmails>(invited)
            .AddSingleton<ISignInCodeOutbox>(outbox)
            .AddScoped(_ => dataSource.CreateConnection())
            .AddSignInModule(configuration)
            .BuildServiceProvider(new ServiceProviderOptions { ValidateOnBuild = true, ValidateScopes = true });
        return new SignInTestServices(dataSource, services, time, invited, outbox, codes);
    }

    /// <summary>Empties the tables and puts the fakes back to their start.</summary>
    public async Task ResetAsync(IEnumerable<string> invited, CancellationToken cancellationToken)
    {
        await using var command = DataSource.CreateCommand(
            "TRUNCATE signin.codes, signin.code_requests, signin.sessions RESTART IDENTITY");
        await command.ExecuteNonQueryAsync(cancellationToken);
        Time.Now = Start;
        Invited.Emails.Clear();
        Invited.Emails.UnionWith(invited);
        Outbox.Queued.Clear();
        Codes.Next = 100_000;
    }

    public async ValueTask DisposeAsync()
    {
        await Services.DisposeAsync();
        await DataSource.DisposeAsync();
    }
}
