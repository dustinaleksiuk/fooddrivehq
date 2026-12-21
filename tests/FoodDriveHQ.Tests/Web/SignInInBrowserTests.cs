using System.Text.RegularExpressions;
using Microsoft.Playwright;
using static Microsoft.Playwright.Assertions;

namespace FoodDriveHQ.Tests.Web;

/// <summary>
/// Acceptance test of the first slice (0017 D11) in a real browser, against the running app,
/// Postgres and Mailpit: ask for a code, read it from the email, type it in (a wrong one
/// first), see the "me" page, sign out. Once with JavaScript, where htmx boosts the forms,
/// and once without, where they are plain forms (0022 D4).
/// </summary>
public sealed partial class SignInInBrowserTests(RunningApp running, Browser browser) : IClassFixture<Browser>
{
    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task APlatformAdminSignsInWithAnEmailedCodeAndSignsOut(bool javaScript)
    {
        var admin = RunningApp.PlatformAdmins[javaScript ? 0 : 1];
        await using var context = await browser.Chromium.NewContextAsync(new()
        {
            BaseURL = running.WebAddress.ToString(),
            JavaScriptEnabled = javaScript,
        });
        var page = await context.NewPageAsync();
        // Script errors, and any failed response but the wrong code's (a missing file, say).
        var problems = new List<string>();
        page.PageError += (_, error) => problems.Add($"Script error: {error}");
        page.Response += (_, response) =>
        {
            var wrongCode = response.Status == 400 && response.Url.EndsWith("/sign-in/code", StringComparison.Ordinal);
            if (response.Status >= 400 && !wrongCode)
            {
                problems.Add($"{response.Status} for {response.Request.Method} {response.Url}");
            }
        };
        var htmxPosts = 0;
        page.Request += (_, request) =>
        {
            if (request.Method == "POST" && request.Headers.ContainsKey("hx-request"))
            {
                htmxPosts++;
            }
        };

        // Nobody is signed in, so the home page leads to sign-in.
        await page.GotoAsync("/");
        await Expect(page).ToHaveURLAsync(SignInUrl());
        await Expect(page.GetByRole(AriaRole.Heading, new() { Name = "Sign in" })).ToBeVisibleAsync();

        await page.GetByLabel("Email").FillAsync(admin);
        await page.GetByRole(AriaRole.Button, new() { Name = "Email me a code" }).ClickAsync();
        await Expect(page.GetByRole(AriaRole.Heading, new() { Name = "Check your email" })).ToBeVisibleAsync();
        await Expect(page).ToHaveTitleAsync("Check your email · Food Drive HQ");

        using var mailpit = new Mailpit(running);
        var email = await mailpit.WaitForEmailToAsync(admin, TimeSpan.FromSeconds(30), TestContext.Current.CancellationToken);
        var digits = DigitsPattern().Match(email.Text).Value;

        // A wrong code: the same page again, with the one answer every failure gets (0017 D5).
        await page.GetByLabel("Code").FillAsync(digits == "000000" ? "111111" : "000000");
        await page.GetByRole(AriaRole.Button, new() { Name = "Sign in" }).ClickAsync();
        await Expect(page.GetByRole(AriaRole.Alert)).ToContainTextAsync("wrong or has expired");

        await page.GetByLabel("Code").FillAsync(digits);
        await page.GetByRole(AriaRole.Button, new() { Name = "Sign in" }).ClickAsync();
        await Expect(page).ToHaveURLAsync(MeUrl());
        await Expect(page.GetByRole(AriaRole.Heading, new() { Name = "You're signed in" })).ToBeVisibleAsync();
        await Expect(page.GetByText(admin)).ToBeVisibleAsync();
        await Expect(page.GetByText("Platform admin")).ToBeVisibleAsync();

        // Still signed in on a fresh visit.
        await page.GotoAsync("/");
        await Expect(page).ToHaveURLAsync(MeUrl());

        await page.GetByRole(AriaRole.Button, new() { Name = "Sign out" }).ClickAsync();
        await Expect(page.GetByText("You're signed out.")).ToBeVisibleAsync();
        await page.GotoAsync("/me");
        await Expect(page).ToHaveURLAsync(SignInUrl());

        if (javaScript)
        {
            // htmx sent the forms (hx-boost), rather than the browser.
            Assert.True(htmxPosts >= 4, $"Expected htmx to send each form; it sent {htmxPosts}.");
        }
        else
        {
            Assert.Equal(0, htmxPosts);
        }

        Assert.True(problems.Count == 0, string.Join("\n", problems));
    }

    [GeneratedRegex(@"/sign-in(\?.*)?$")]
    private static partial Regex SignInUrl();

    [GeneratedRegex("/me$")]
    private static partial Regex MeUrl();

    [GeneratedRegex(@"\b\d{6}\b")]
    private static partial Regex DigitsPattern();
}
