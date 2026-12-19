[assembly: AssemblyFixture(typeof(FoodDriveHQ.Tests.RunningApp))]

namespace FoodDriveHQ.Tests;

/// <summary>
/// The whole local stack (Postgres in Docker + the app) started once for the test run through
/// the Aspire AppHost, with a throwaway database (0013 D8). The app migrates it at startup.
/// </summary>
public sealed class RunningApp : IAsyncLifetime
{
    private static readonly TimeSpan Timeout = TimeSpan.FromMinutes(3);

    private DistributedApplication? app;

    public DistributedApplication App => app ?? throw new InvalidOperationException("The stack hasn't started.");

    /// <summary>The throwaway database's connection string.</summary>
    public string ConnectionString { get; private set; } = "";

    public async ValueTask InitializeAsync()
    {
        var cancellationToken = TestContext.Current.CancellationToken;

        var appHost = await DistributedApplicationTestingBuilder
            .CreateAsync<Projects.FoodDriveHQ_AppHost>(["--Postgres:Throwaway=true"], cancellationToken);
        app = await appHost.BuildAsync(cancellationToken).WaitAsync(Timeout, cancellationToken);
        await app.StartAsync(cancellationToken).WaitAsync(Timeout, cancellationToken);

        // Healthy means the app has started, so its migrations have run.
        await app.ResourceNotifications
            .WaitForResourceHealthyAsync("web", cancellationToken)
            .WaitAsync(Timeout, cancellationToken);

        ConnectionString = await app.GetConnectionStringAsync("fooddrivehq", cancellationToken)
            ?? throw new InvalidOperationException("No connection string for the database.");
    }

    public async ValueTask DisposeAsync()
    {
        if (app is not null)
        {
            await app.DisposeAsync();
        }
    }
}
