using FoodDriveHQ.Messaging;
using FoodDriveHQ.Messaging.Data;
using FoodDriveHQ.Messaging.Delivery;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using Npgsql;

namespace FoodDriveHQ.Tests.Messaging;

/// <summary>
/// The provider (Mailjet or Mailpit), faked (0013 D4): it gives the answer the test or trace
/// chose and records every email it actually delivered, and when. Its answers are the spec's
/// <c>Answer</c>: <c>LostAnswer</c> delivers and then throws, as a dropped connection would.
/// </summary>
internal sealed class FakeEmailSender(TimeProvider time) : IEmailSender
{
    public sealed record Delivery(EmailToSend Email, DateTimeOffset At);

    /// <summary>The spec's answer for the next call: Delivered, Transient, Permanent or LostAnswer.</summary>
    public string NextAnswer { get; set; } = "Delivered";

    public List<Delivery> Deliveries { get; } = [];

    public int Calls { get; private set; }

    public bool IsConfigured => true;

    public async Task<SendResult> SendAsync(EmailToSend email, CancellationToken cancellationToken)
    {
        Calls++;
        switch (NextAnswer)
        {
            case "NoAnswer": // not in the spec: the provider never answers, so the call times out
                await Task.Delay(Timeout.Infinite, cancellationToken);
                throw new InvalidOperationException("Unreachable.");
            case "Delivered":
                Deliveries.Add(new Delivery(email, time.GetUtcNow()));
                return new SendResult(SendAnswer.Delivered);
            case "Transient":
                return new SendResult(SendAnswer.Transient, "451 try again later");
            case "Permanent":
                return new SendResult(SendAnswer.Permanent, "550 no such mailbox");
            case "LostAnswer":
                Deliveries.Add(new Delivery(email, time.GetUtcNow()));
                throw new IOException("The connection dropped before the provider answered.");
            default:
                throw new InvalidOperationException($"Unknown answer {NextAnswer}.");
        }
    }

    public void Reset()
    {
        NextAnswer = "Delivered";
        Deliveries.Clear();
        Calls = 0;
    }
}

/// <summary>
/// The messaging module wired as the app wires it (without the worker), against its own database
/// on the test Postgres, with a manual clock and the fake provider.
/// </summary>
internal sealed class MessagingTestServices : IAsyncDisposable
{
    public static readonly DateTimeOffset Start = new(2027, 9, 1, 0, 0, 0, TimeSpan.Zero);

    private MessagingTestServices(NpgsqlDataSource dataSource, NpgsqlDataSource appDataSource, ServiceProvider services, ManualTime time, FakeEmailSender sender)
    {
        DataSource = dataSource;
        this.appDataSource = appDataSource;
        Services = services;
        Time = time;
        Sender = sender;
    }

    // The module under test connects as the app does, so a grant a migration forgot fails its tests.
    private readonly NpgsqlDataSource appDataSource;

    /// <summary>The tests' own view of the database, as its owner (0018 D2).</summary>
    public NpgsqlDataSource DataSource { get; }

    public ServiceProvider Services { get; }

    public ManualTime Time { get; }

    public FakeEmailSender Sender { get; }

    /// <summary>Creates (or recreates) the database <paramref name="name"/> and migrates it.</summary>
    public static async Task<MessagingTestServices> CreateAsync(
        RunningApp running, string name, IDictionary<string, string?> settings, CancellationToken cancellationToken)
    {
        var database = await TestDatabases.RecreateAsync(running, name, cancellationToken);
        await using (var db = new MessagingDbContext(MessagingModule.Configure(
            new DbContextOptionsBuilder<MessagingDbContext>(), TestDatabases.Unpooled(database.Owner)).Options))
        {
            await db.Database.MigrateAsync(cancellationToken);
        }

        var dataSource = NpgsqlDataSource.Create(database.Owner);
        var appDataSource = NpgsqlDataSource.Create(database.App);
        var time = new ManualTime(Start);
        var sender = new FakeEmailSender(time);
        var configuration = new ConfigurationBuilder().AddInMemoryCollection(settings).Build();
        var services = new ServiceCollection()
            .AddLogging()
            .AddSingleton<TimeProvider>(time)
            .AddSingleton<IEmailSender>(sender)
            .AddScoped(_ => appDataSource.CreateConnection())
            .AddMessagingModule(configuration)
            .BuildServiceProvider(new ServiceProviderOptions { ValidateOnBuild = true, ValidateScopes = true });
        return new MessagingTestServices(dataSource, appDataSource, services, time, sender);
    }

    /// <summary>Empties the outbox, restarts lease tokens at 1, and puts the fakes back to their start.</summary>
    public async Task ResetAsync(CancellationToken cancellationToken)
    {
        await using var command = DataSource.CreateCommand(
            "TRUNCATE messaging.messages RESTART IDENTITY; ALTER SEQUENCE messaging.lease_tokens RESTART");
        await command.ExecuteNonQueryAsync(cancellationToken);
        Time.Now = Start;
        Sender.Reset();
    }

    /// <summary>Runs <paramref name="run"/> on operation <typeparamref name="TOperation"/> in a scope of its own, as the worker does.</summary>
    public async Task<TResult> RunAsync<TOperation, TResult>(Func<TOperation, Task<TResult>> run)
        where TOperation : notnull
    {
        await using var scope = Services.CreateAsyncScope();
        return await run(scope.ServiceProvider.GetRequiredService<TOperation>());
    }

    public async ValueTask DisposeAsync()
    {
        await Services.DisposeAsync();
        await appDataSource.DisposeAsync();
        await DataSource.DisposeAsync();
    }
}
