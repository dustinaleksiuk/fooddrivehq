using System.Globalization;

namespace Microsoft.Extensions.Hosting;

// A container health check for images with no shell or curl (the chiseled runtime image).
// Compose runs `dotnet FoodDriveHQ.Web.dll --health-check`: a second, short-lived process that
// asks the running app for /health and exits 0 (healthy) or 1, without starting a web host.
public static class HealthProbe
{
    public const string Argument = "--health-check";

    public static bool IsRequested(string[] args) => args.Contains(Argument);

    public static async Task<int> RunAsync()
    {
        // The app listens on the first port in ASPNETCORE_HTTP_PORTS (8080 in the image).
        var ports = Environment.GetEnvironmentVariable("ASPNETCORE_HTTP_PORTS") ?? "8080";
        var port = int.Parse(ports.Split([',', ';'])[0].Trim(), CultureInfo.InvariantCulture);
        var url = new Uri($"http://127.0.0.1:{port}{Extensions.HealthEndpointPath}");

        using var client = new HttpClient { Timeout = TimeSpan.FromSeconds(5) };
        try
        {
            using var response = await client.GetAsync(url).ConfigureAwait(false);
            return response.IsSuccessStatusCode ? 0 : 1;
        }
        catch (HttpRequestException)
        {
            return 1;
        }
        catch (TaskCanceledException)
        {
            return 1; // Timed out.
        }
    }
}
