using Microsoft.Playwright;

namespace FoodDriveHQ.Tests.Web;

/// <summary>
/// Headless Chromium for the acceptance tests (0013, 0017 consequences), started once per test
/// class. Installs the browser on first use (into ~/.cache/ms-playwright), so a new machine
/// needs no extra step. CI also installs the libraries Chromium needs (ci.yml).
/// </summary>
public sealed class Browser : IAsyncLifetime
{
    private IPlaywright? playwright;
    private IBrowser? browser;

    public IBrowser Chromium => browser ?? throw new InvalidOperationException("The browser hasn't started.");

    public async ValueTask InitializeAsync()
    {
        var exitCode = await Task.Run(() => Microsoft.Playwright.Program.Main(["install", "--only-shell", "chromium"]));
        if (exitCode != 0)
        {
            throw new InvalidOperationException($"Installing Playwright's Chromium failed (exit code {exitCode}).");
        }

        playwright = await Playwright.CreateAsync();
        browser = await playwright.Chromium.LaunchAsync(new() { Headless = true });
    }

    public async ValueTask DisposeAsync()
    {
        if (browser is not null)
        {
            await browser.DisposeAsync();
        }

        playwright?.Dispose();
    }
}
