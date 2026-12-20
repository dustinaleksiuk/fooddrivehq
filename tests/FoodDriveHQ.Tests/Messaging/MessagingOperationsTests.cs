using FoodDriveHQ.Messaging;
using FoodDriveHQ.Messaging.Delivery;
using FoodDriveHQ.Messaging.Operations;
using Npgsql;

namespace FoodDriveHQ.Tests.Messaging;

/// <summary>
/// What the trace replay can't cover: the timing the spec leaves out (leases running out, the
/// look-ahead before calling the provider, the wait before a retry), which message a worker picks,
/// a provider that never answers, and joining the caller's transaction. Runs with the default
/// settings, except a one-second send timeout so the timeout test is quick.
/// </summary>
public sealed class MessagingOperationsTests(MessagingOperationsTests.Database database)
    : IAsyncLifetime, IClassFixture<MessagingOperationsTests.Database>
{
    private static readonly TimeSpan Lease = TimeSpan.FromMinutes(5);
    private static readonly TimeSpan SendTimeout = TimeSpan.FromSeconds(1);
    private static readonly TimeSpan Second = TimeSpan.FromSeconds(1);

    private static CancellationToken Cancel => TestContext.Current.CancellationToken;

    private MessagingTestServices App => database.App;

    // Tests in one class run one after another, so they share a database and reset it.
    public async ValueTask InitializeAsync() => await App.ResetAsync(Cancel);

    public ValueTask DisposeAsync() => ValueTask.CompletedTask;

    [Fact]
    public async Task AWorkerClaimsTheOldestReadyMessage()
    {
        var first = await RequestAsync();
        await RequestAsync();

        Assert.Equal(first, (await ClaimAsync())!.MessageId);
    }

    [Fact]
    public async Task ARetryWaitsLongerAfterEachAttempt()
    {
        var id = await RequestAsync();
        App.Sender.NextAnswer = "Transient";
        await AttemptAsync();

        Later(TimeSpan.FromMinutes(1) - Second);
        Assert.Null(await ClaimAsync());
        Later(Second);
        await AttemptAsync();   // the second attempt, also transient

        Later(TimeSpan.FromMinutes(2) - Second);
        Assert.Null(await ClaimAsync());
        Later(Second);
        Assert.Equal(id, (await ClaimAsync())!.MessageId);
    }

    [Fact]
    public async Task AMessageIsNotClaimedAtItsExpiryAndIsThenMarkedExpired()
    {
        var expires = App.Time.Now + TimeSpan.FromMinutes(10);
        await RequestAsync(expires);
        var other = await RequestAsync(expires + Second);

        Later(TimeSpan.FromMinutes(10)); // spec: expiredOn when today >= expiresAt
        Assert.Equal(other, (await ClaimAsync())!.MessageId);
        Assert.Equal(1, await App.RunAsync<MarkExpired, int>(op => op.HandleAllAsync(Cancel)));
        Assert.Equal(["Expired", "InFlight"], await StatusesAsync());
    }

    [Fact]
    public async Task TheProviderIsCalledOnlyIfTheLeaseOutlastsTheCall()
    {
        await RequestAsync();
        var lease = (await ClaimAsync())!;

        Later(Lease - SendTimeout); // the lease would run out just as the call has to end
        Assert.Null(await SendAsync(lease));

        Later(-Second);
        Assert.NotNull(await SendAsync(lease));
        Assert.Equal(1, App.Sender.Calls);
    }

    [Fact]
    public async Task TheProviderIsCalledOnlyIfTheMessageOutlastsTheCall()
    {
        var expires = App.Time.Now + TimeSpan.FromMinutes(2);
        await RequestAsync(expires);
        Later(TimeSpan.FromMinutes(1));
        var lease = (await ClaimAsync())!;

        App.Time.Now = expires - SendTimeout; // 0012 D2: it would arrive at its expiry
        Assert.Null(await SendAsync(lease));

        App.Time.Now = expires - SendTimeout - Second;
        Assert.NotNull(await SendAsync(lease));
    }

    [Fact]
    public async Task TheWorkerTakesBackOnlyLeasesThatHaveRunOut()
    {
        var first = await RequestAsync();
        await RequestAsync();
        await ClaimAsync();
        Later(Second);
        await ClaimAsync();

        Later(Lease - (2 * Second));
        Assert.Equal(0, await App.RunAsync<ExpireLease, int>(op => op.HandleRunOutAsync(Cancel)));
        Later(Second); // the first lease ends now
        Assert.Equal(1, await App.RunAsync<ExpireLease, int>(op => op.HandleRunOutAsync(Cancel)));

        Assert.Equal(["Pending", "InFlight"], await StatusesAsync());
        Assert.Equal(first, (await ClaimAsync())!.MessageId);   // retried at once, its second attempt
        Assert.Equal(2, await ScalarAsync<int>($"SELECT attempts FROM messaging.messages WHERE id = {first}"));
    }

    [Fact]
    public async Task ALeaseLostOnTheLastAttemptMarksTheMessageFailed()
    {
        await RequestAsync();
        for (var attempt = 1; attempt <= 5; attempt++)
        {
            Assert.NotNull(await ClaimAsync());
            Later(Lease);
            await App.RunAsync<ExpireLease, int>(op => op.HandleRunOutAsync(Cancel));
        }

        Assert.Equal(["Failed"], await StatusesAsync());
        Assert.Null(await ClaimAsync());
    }

    [Fact]
    public async Task AnswersAfterATakeoverAreNotRecorded()
    {
        var id = await RequestAsync();
        var mine = (await ClaimAsync())!;
        await App.RunAsync<ExpireLease, bool>(op => op.HandleAsync(id, Cancel));
        var theirs = (await ClaimAsync())!;

        Assert.False(await RecordAsync(mine, new SendResult(SendAnswer.Delivered)));
        Assert.Equal(theirs.Token, await ScalarAsync<long>("SELECT lease_token FROM messaging.messages"));
    }

    [Fact]
    public async Task ALostAnswerIsRetriedAndExplained()
    {
        await RequestAsync();
        App.Sender.NextAnswer = "LostAnswer";
        await AttemptAsync();

        Assert.Single(App.Sender.Deliveries);
        Assert.Equal(["Pending"], await StatusesAsync());
        Assert.Contains("connection dropped", await ScalarAsync<string>("SELECT last_error FROM messaging.messages"), StringComparison.Ordinal);
    }

    [Fact]
    public async Task AProviderThatNeverAnswersTimesOutAndIsRetried()
    {
        await RequestAsync();
        App.Sender.NextAnswer = "NoAnswer";
        var lease = (await ClaimAsync())!;

        var result = (await SendAsync(lease))!;

        Assert.Equal(SendAnswer.Transient, result.Answer);
        Assert.StartsWith("No answer within", result.Error, StringComparison.Ordinal);
    }

    [Fact]
    public async Task APermanentErrorFailsTheMessageAtOnce()
    {
        await RequestAsync();
        App.Sender.NextAnswer = "Permanent";
        await AttemptAsync();

        Assert.Equal(["Failed"], await StatusesAsync());
        Assert.Equal(1, await ScalarAsync<int>("SELECT attempts FROM messaging.messages"));
    }

    [Fact]
    public async Task AMessageCantBeRequestedAlreadyExpired() =>
        await Assert.ThrowsAsync<ArgumentOutOfRangeException>(() => RequestAsync(App.Time.Now));

    [Theory]
    [InlineData(true, 1)]
    [InlineData(false, 0)]
    public async Task ARequestIsQueuedOnlyIfTheCallersTransactionCommits(bool commit, int queued)
    {
        await using (var scope = App.Services.CreateAsyncScope())
        {
            var connection = scope.ServiceProvider.GetRequiredService<NpgsqlConnection>();
            await connection.OpenAsync(Cancel);
            await using var transaction = await connection.BeginTransactionAsync(Cancel);
            await scope.ServiceProvider.GetRequiredService<RequestMessage>().HandleAsync(Email(), null, Cancel);
            if (commit)
            {
                await transaction.CommitAsync(Cancel);
            }
            else
            {
                await transaction.RollbackAsync(Cancel);
            }
        }

        Assert.Equal(queued, await ScalarAsync<long>("SELECT count(*) FROM messaging.messages"));
    }

    private static OutgoingEmail Email() => new("Test", "pat@example.org", "Hello", "Hello, Pat.");

    private void Later(TimeSpan by) => App.Time.Now += by;

    private Task<long> RequestAsync(DateTimeOffset? expiresAt = null) =>
        App.RunAsync<RequestMessage, long>(op => op.HandleAsync(Email(), expiresAt, Cancel));

    private Task<Lease?> ClaimAsync() => App.RunAsync<ClaimMessage, Lease?>(op => op.HandleAsync(Cancel));

    private Task<SendResult?> SendAsync(Lease lease) => App.RunAsync<SendMessage, SendResult?>(op => op.HandleAsync(lease, Cancel));

    private Task<bool> RecordAsync(Lease lease, SendResult result) =>
        App.RunAsync<RecordOutcome, bool>(op => op.HandleAsync(lease, result, Cancel));

    // Claim, send and record, as the worker does.
    private async Task AttemptAsync()
    {
        var lease = (await ClaimAsync())!;
        Assert.True(await RecordAsync(lease, (await SendAsync(lease))!));
    }

    private async Task<List<string>> StatusesAsync()
    {
        await using var command = App.DataSource.CreateCommand("SELECT status FROM messaging.messages ORDER BY id");
        await using var reader = await command.ExecuteReaderAsync(Cancel);
        var statuses = new List<string>();
        while (await reader.ReadAsync(Cancel))
        {
            statuses.Add(reader.GetString(0));
        }

        return statuses;
    }

    private async Task<T> ScalarAsync<T>(string sql)
    {
        await using var command = App.DataSource.CreateCommand(sql);
        return (T)(await command.ExecuteScalarAsync(Cancel))!;
    }

    public sealed class Database(RunningApp running) : IAsyncLifetime
    {
        internal MessagingTestServices App { get; private set; } = null!;

        public async ValueTask InitializeAsync() =>
            App = await MessagingTestServices.CreateAsync(
                running.ConnectionString, "messaging_operations",
                new Dictionary<string, string?> { ["Messaging:SendTimeout"] = "00:00:01" }, TestContext.Current.CancellationToken);

        public async ValueTask DisposeAsync() => await App.DisposeAsync();
    }
}
