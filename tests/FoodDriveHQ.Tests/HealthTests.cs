namespace FoodDriveHQ.Tests;

public class HealthTests(RunningApp running)
{
    [Fact]
    public async Task HealthIsOkWhenTheDatabaseIsReachable()
    {
        var cancellationToken = TestContext.Current.CancellationToken;

        using var http = running.App.CreateHttpClient("web");
        using var response = await http.GetAsync(new Uri("/health", UriKind.Relative), cancellationToken);

        Assert.Equal(System.Net.HttpStatusCode.OK, response.StatusCode);
        Assert.Equal("Healthy", await response.Content.ReadAsStringAsync(cancellationToken));
    }
}
