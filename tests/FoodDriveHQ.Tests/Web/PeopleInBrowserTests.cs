using System.Text.RegularExpressions;
using Microsoft.Playwright;
using static Microsoft.Playwright.Assertions;

namespace FoodDriveHQ.Tests.Web;

/// <summary>
/// Acceptance test of 0024 D9's second stage in a real browser: a platform admin creates a food
/// drive, adds people, gives and takes away a role, switches staff off, and removes someone. With
/// JavaScript (htmx) and without (0022 D4).
/// </summary>
public sealed class PeopleInBrowserTests(RunningApp running, Browser browser) : IClassFixture<Browser>
{
    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task APlatformAdminSetsUpAFoodDriveAndItsPeople(bool javaScript)
    {
        var name = javaScript ? "js" : "no-js";
        var ann = $"ann-{name}@example.org";
        var slug = $"browser-{name}";

        // Signed in over HTTP; signing in with a browser is SignInInBrowserTests'.
        using var client = new PageClient(running);
        await client.SignInAsync($"people-{name}@example.org");

        await using var context = await browser.Chromium.NewContextAsync(new()
        {
            BaseURL = running.WebAddress.ToString(),
            JavaScriptEnabled = javaScript,
        });
        await context.AddCookiesAsync(client.Cookies.Select(c =>
            new Cookie { Name = c.Key, Value = c.Value, Domain = running.WebAddress.Host, Path = "/", Secure = true, HttpOnly = true }));
        var page = await context.NewPageAsync();
        var problems = new List<string>();
        page.PageError += (_, error) => problems.Add($"Script error: {error}");
        page.Response += (_, response) =>
        {
            if (response.Status >= 400)
            {
                problems.Add($"{response.Status} for {response.Request.Method} {response.Url}");
            }
        };

        await page.GotoAsync("/me");
        await page.GetByRole(AriaRole.Link, new() { Name = "Food drives" }).ClickAsync();
        await page.GetByLabel("Name").FillAsync($"Browser {name}");
        await ClickAsync("Create food drive");
        await Expect(page.GetByLabel("Web address")).ToHaveValueAsync(slug);
        await ClickAsync("Create food drive");
        await Expect(page.GetByRole(AriaRole.Heading, new() { Name = $"People in Browser {name}" })).ToBeVisibleAsync();
        await Expect(page).ToHaveURLAsync(new Regex($"/d/{slug}/people$"));

        await page.GetByLabel("Email").FillAsync(ann);
        await page.GetByLabel("Role", new() { Exact = true }).Last.SelectOptionAsync("Call-centre staff");
        await page.GetByRole(AriaRole.Button, new() { Name = "Add", Exact = true }).ClickAsync();
        await Expect(page.GetByText(ann)).ToBeVisibleAsync();

        await ClickAsync($"Switch off {ann}");
        await Expect(page.GetByText("Call-centre staff (switched off)")).ToBeVisibleAsync();
        await ClickAsync($"Switch on {ann}");
        await Expect(page.GetByText("(switched off)")).ToHaveCountAsync(0);

        // One role: nothing to take away. Two: either.
        await Expect(page.GetByRole(AriaRole.Button, new() { Name = "Remove role" })).ToHaveCountAsync(0);
        await page.GetByText("Add another role").ClickAsync();
        await page.GetByLabel("Role", new() { Exact = true }).First.SelectOptionAsync("Food drive admin");
        await ClickAsync($"Add role to {ann}");
        await Expect(page.GetByRole(AriaRole.Button, new() { Name = "Remove role" })).ToHaveCountAsync(2);
        await ClickAsync($"Remove role Call-centre staff from {ann}");
        await Expect(page.GetByRole(AriaRole.Button, new() { Name = "Remove role" })).ToHaveCountAsync(0);

        await page.GetByRole(AriaRole.Link, new() { Name = $"Remove {ann}" }).ClickAsync();
        await Expect(page.GetByRole(AriaRole.Heading, new() { Name = $"Remove from Browser {name}?" })).ToBeVisibleAsync();
        await Expect(page.GetByText("Food drive admin")).ToBeVisibleAsync();
        await ClickAsync("Remove");
        await Expect(page.GetByText("Nobody has a role here yet")).ToBeVisibleAsync();

        Assert.True(problems.Count == 0, string.Join("\n", problems));

        Task ClickAsync(string button) => page.GetByRole(AriaRole.Button, new() { Name = button }).ClickAsync();
    }
}
