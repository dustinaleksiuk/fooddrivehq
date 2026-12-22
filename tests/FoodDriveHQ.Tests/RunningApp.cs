[assembly: AssemblyFixture(typeof(FoodDriveHQ.Tests.RunningApp))]

namespace FoodDriveHQ.Tests;

/// <summary>
/// The whole local stack (Postgres in Docker + the app) started once for the test run through
/// the Aspire AppHost, with a throwaway database (0013 D8), its users made and its migrations run as on
/// the server, before the app starts (0018).
/// </summary>
public sealed class RunningApp : IAsyncLifetime
{
    private static readonly TimeSpan Timeout = TimeSpan.FromMinutes(3);

    /// <summary>The first platform admins the app is started with (0024 D6). Each test that asks for a code has its own, since a new code cancels the
    /// address's earlier one (0017 D3).</summary>
    public static readonly IReadOnlyList<string> PlatformAdmins =
        ["browser-js@example.org", "browser-no-js@example.org", "pages@example.org", "pages-invited@example.org",
            "people@example.org", "people-js@example.org", "people-no-js@example.org"];

    private DistributedApplication? app;

    public DistributedApplication App => app ?? throw new InvalidOperationException("The stack hasn't started.");

    /// <summary>The throwaway database, as the superuser: for tests' own setup and checks.</summary>
    public string ConnectionString { get; private set; } = "";

    /// <summary>The same database as the migration user, which owns the schemas (0018 D2).</summary>
    public string MigratorConnectionString { get; private set; } = "";

    /// <summary>The same database as the app's own user: how the app connects (0018 D2).</summary>
    public string AppConnectionString { get; private set; } = "";

    /// <summary>The app's own address (plain HTTP, like local development).</summary>
    public Uri WebAddress => App.GetEndpoint("web", "http");

    /// <summary>A client for the app that doesn't follow redirects, so tests can see them.</summary>
    public HttpClient CreateClient() =>
        new(new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false }) { BaseAddress = WebAddress };

    public async ValueTask InitializeAsync()
    {
        var cancellationToken = TestContext.Current.CancellationToken;

        var appHost = await DistributedApplicationTestingBuilder
            .CreateAsync<Projects.FoodDriveHQ_AppHost>(
                ["--Postgres:Throwaway=true", .. PlatformAdmins.Select((email, i) => $"--Access:PlatformAdmins:{i}={email}")],
                cancellationToken);
        app = await appHost.BuildAsync(cancellationToken).WaitAsync(Timeout, cancellationToken);
        await app.StartAsync(cancellationToken).WaitAsync(Timeout, cancellationToken);

        // Healthy means the app has started, so the migrations have run before it.
        await app.ResourceNotifications
            .WaitForResourceHealthyAsync("web", cancellationToken)
            .WaitAsync(Timeout, cancellationToken);

        ConnectionString = await ConnectionStringAsync("fooddrivehq");
        MigratorConnectionString = await ConnectionStringAsync("migrator-database");
        AppConnectionString = await ConnectionStringAsync("app-database");

        async Task<string> ConnectionStringAsync(string name) =>
            await app.GetConnectionStringAsync(name, cancellationToken)
                ?? throw new InvalidOperationException($"No connection string {name}.");
    }

    public async ValueTask DisposeAsync()
    {
        if (app is not null)
        {
            await app.DisposeAsync();
        }
    }
}
