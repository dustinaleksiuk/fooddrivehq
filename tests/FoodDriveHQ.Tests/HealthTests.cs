namespace FoodDriveHQ.Tests;

// Starts the whole local stack (Postgres in Docker + the app) through the Aspire AppHost.
public class HealthTests
{
    private static readonly TimeSpan Timeout = TimeSpan.FromMinutes(3);

    [Fact]
    public async Task HealthIsOkWhenTheDatabaseIsReachable()
    {
        var cancellationToken = TestContext.Current.CancellationToken;

        var appHost = await DistributedApplicationTestingBuilder
            .CreateAsync<Projects.FoodDriveHQ_AppHost>(["--Postgres:Throwaway=true"], cancellationToken);
        await using var app = await appHost.BuildAsync(cancellationToken).WaitAsync(Timeout, cancellationToken);
        await app.StartAsync(cancellationToken).WaitAsync(Timeout, cancellationToken);

        await app.ResourceNotifications
            .WaitForResourceHealthyAsync("web", cancellationToken)
            .WaitAsync(Timeout, cancellationToken);

        using var http = app.CreateHttpClient("web");
        using var response = await http.GetAsync(new Uri("/health", UriKind.Relative), cancellationToken);

        Assert.Equal(System.Net.HttpStatusCode.OK, response.StatusCode);
        Assert.Equal("Healthy", await response.Content.ReadAsStringAsync(cancellationToken));
    }
}
