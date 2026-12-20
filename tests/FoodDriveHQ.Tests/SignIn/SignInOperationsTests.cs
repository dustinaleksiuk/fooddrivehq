using System.Net;
using FoodDriveHQ.SignIn;
using FoodDriveHQ.SignIn.Operations;

namespace FoodDriveHQ.Tests.SignIn;

/// <summary>
/// What the trace replay can't cover well: the exact edges of each time limit (random traces
/// rarely land on them; an off-by-one in the request window survived the replay), and rules
/// that aren't in the spec (the per-IP limit, the code's digits, tokens stored only as hashes).
/// Runs with the decided limits (0017), not the spec's small instance.
/// </summary>
public sealed class SignInOperationsTests(SignInOperationsTests.Database database) : IAsyncLifetime, IClassFixture<SignInOperationsTests.Database>
{
    private const string Pat = "pat@example.org";

    private static CancellationToken Cancel => TestContext.Current.CancellationToken;

    private SignInTestServices App => database.App;

    // Tests in one class run one after another, so they share a database and reset it.
    public async ValueTask InitializeAsync() => await App.ResetAsync([Pat], Cancel);

    public ValueTask DisposeAsync() => ValueTask.CompletedTask;

    [Fact]
    public async Task ARequestLeavesTheWindowExactlyAnHourLater()
    {
        for (var i = 0; i < 5; i++)
        {
            Assert.True((await RequestCodeAsync(Pat)).IsOk);
        }

        Later(TimeSpan.FromHours(1) - TimeSpan.FromSeconds(1));
        Assert.Equal(RefusalReason.TooManyRequests, (await RequestCodeAsync(Pat)).Refusal);

        Later(TimeSpan.FromSeconds(1)); // now - t == window: no longer recent (spec: now - t < REQUEST_WINDOW)
        Assert.True((await RequestCodeAsync(Pat)).IsOk);
    }

    [Fact]
    public async Task ACodeStopsWorkingExactlyAtItsLifetimeWithoutChargingATry()
    {
        await RequestCodeAsync(Pat);
        var digits = App.Outbox.Queued.Single().Digits;

        Later(TimeSpan.FromMinutes(10)); // spec codeLive: now < issuedAt + CODE_TTL
        Assert.Equal(RefusalReason.CodeInvalid, (await EnterCodeAsync(Pat, digits)).Refusal);
        Assert.Equal(0, await ScalarAsync<int>("SELECT tries FROM signin.codes"));
    }

    [Fact]
    public async Task ACodeWorksUpToItsLastMoment()
    {
        await RequestCodeAsync(Pat);
        Later(TimeSpan.FromMinutes(10) - TimeSpan.FromSeconds(1));

        Assert.True((await EnterCodeAsync(Pat, App.Outbox.Queued.Single().Digits)).IsOk);
    }

    [Fact]
    public async Task ASessionEndsExactlyNinetyDaysAfterItsLastUse()
    {
        var token = await SignInAsync();

        Later(TimeSpan.FromDays(90) - TimeSpan.FromSeconds(1));
        Assert.True((await UseSessionAsync(token)).IsOk); // renewed here

        Later(TimeSpan.FromDays(90)); // spec sessionLive: now < lastUsed + SESSION_IDLE
        Assert.Equal(RefusalReason.SessionInvalid, (await UseSessionAsync(token)).Refusal);
    }

    [Fact]
    public async Task OneIpAddressMayAskForTwentyCodesAnHourForAnyEmails()
    {
        var address = IPAddress.Parse("203.0.113.7");
        for (var i = 0; i < 20; i++)
        {
            Assert.True((await RequestCodeAsync($"person{i}@example.org", address)).IsOk);
        }

        Assert.Equal(RefusalReason.TooManyRequests, (await RequestCodeAsync("person20@example.org", address)).Refusal);
        Assert.True((await RequestCodeAsync("person20@example.org", IPAddress.Parse("203.0.113.8"))).IsOk);

        // The refused request wasn't counted.
        Assert.Equal(20, await ScalarAsync<long>("SELECT count(*) FROM signin.code_requests WHERE ip_address = '203.0.113.7'"));
    }

    [Fact]
    public async Task EmailsAreTrimmedAndLowerCased()
    {
        Assert.True((await RequestCodeAsync("  Pat@Example.ORG ")).IsOk);
        Assert.Equal(Pat, App.Outbox.Queued.Single().To);

        var outcome = await EnterCodeAsync("PAT@example.org", App.Outbox.Queued.Single().Digits);
        Assert.True(outcome.IsOk);
    }

    [Fact]
    public async Task OnlyTheTokensHashIsStored()
    {
        var token = await SignInAsync();

        Assert.True(token.Length >= 43); // 32 random bytes
        var stored = await ScalarAsync<byte[]>("SELECT token_hash FROM signin.sessions");
        Assert.Equal(System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(token)), stored);
    }

    [Fact]
    public void RealCodesAreSixRandomDigits()
    {
        var generator = new RandomCodeGenerator();
        var codes = Enumerable.Range(0, 200).Select(_ => generator.NewDigits()).ToList();

        Assert.All(codes, c => Assert.Matches("^[0-9]{6}$", c));
        Assert.True(codes.Distinct().Count() > 190);
    }

    private void Later(TimeSpan by) => App.Time.Now += by;

    private async Task<string> SignInAsync()
    {
        await RequestCodeAsync(Pat);
        var outcome = await EnterCodeAsync(Pat, App.Outbox.Queued[^1].Digits);
        return outcome.Value!.Token;
    }

    private Task<Outcome> RequestCodeAsync(string email, IPAddress? address = null) =>
        RunAsync<RequestCode, Outcome>(op => op.HandleAsync(email, address, Cancel));

    private Task<Outcome<NewSession>> EnterCodeAsync(string email, string digits) =>
        RunAsync<EnterCode, Outcome<NewSession>>(op => op.HandleAsync(email, digits, Cancel));

    private Task<Outcome<SessionUser>> UseSessionAsync(string token) =>
        RunAsync<UseSession, Outcome<SessionUser>>(op => op.HandleAsync(token, Cancel));

    private async Task<TResult> RunAsync<TOperation, TResult>(Func<TOperation, Task<TResult>> run)
        where TOperation : notnull
    {
        await using var scope = App.Services.CreateAsyncScope();
        return await run(scope.ServiceProvider.GetRequiredService<TOperation>());
    }

    private async Task<T> ScalarAsync<T>(string sql)
    {
        await using var command = App.DataSource.CreateCommand(sql);
        return (T)(await command.ExecuteScalarAsync(Cancel))!;
    }

    /// <summary>The class's database, created once with the decided limits (0017 defaults).</summary>
    public sealed class Database(RunningApp running) : IAsyncLifetime
    {
        internal SignInTestServices App { get; private set; } = null!;

        public async ValueTask InitializeAsync() =>
            App = await SignInTestServices.CreateAsync(
                running.ConnectionString, "signin_operations", new Dictionary<string, string?>(), TestContext.Current.CancellationToken);

        public async ValueTask DisposeAsync() => await App.DisposeAsync();
    }
}
