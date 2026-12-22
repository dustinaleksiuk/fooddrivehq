using System.Net;
using System.Text.RegularExpressions;
using FoodDriveHQ.Web;
using Npgsql;

namespace FoodDriveHQ.Tests.Web;

/// <summary>
/// Sign-in's pages over plain HTTP, as a browser without JavaScript sees them (0022 D4), against
/// the running app, Postgres and Mailpit. The whole flow in a real browser is in
/// <see cref="SignInInBrowserTests"/>; this covers what a browser hides: status codes,
/// headers, cookie attributes and form tokens.
/// </summary>
public sealed partial class SignInPagesTests(RunningApp running)
{
    private const string Admin = "pages@example.org";

    // Its own address: a code request cancels the address's earlier code (0017 D3), so tests
    // sharing one would spoil each other's codes.
    private const string Invited = "pages-invited@example.org";

    [Fact]
    public async Task APlatformAdminSignsInWithACodeAndOut()
    {
        using var client = new PageClient(running);
        await client.GetAsync("/sign-in");

        var check = await client.PostAsync("/sign-in", new Dictionary<string, string> { ["email"] = Admin });
        Assert.Equal(HttpStatusCode.OK, check.Status);
        Assert.Contains("Check your email", check.Body, StringComparison.Ordinal);

        using var mailpit = new Mailpit(running);
        var email = await mailpit.WaitForEmailToAsync(Admin, TimeSpan.FromSeconds(30), TestContext.Current.CancellationToken);
        var digits = DigitsPattern().Match(email.Text).Value;

        var wrong = await client.PostAsync("/sign-in/code", new Dictionary<string, string> { ["email"] = Admin, ["code"] = OtherThan(digits) });
        Assert.Equal(HttpStatusCode.BadRequest, wrong.Status);
        Assert.Contains("wrong or has expired", wrong.Body, StringComparison.Ordinal);

        var signedIn = await client.PostAsync("/sign-in/code", new Dictionary<string, string> { ["email"] = Admin, ["code"] = digits });
        Assert.Equal(HttpStatusCode.Redirect, signedIn.Status);
        Assert.Equal("/me", signedIn.RedirectTo);

        // 0017 D7: HttpOnly, Secure, SameSite=Lax, lasting as long as a session may go unused.
        var cookie = Assert.Single(client.LastSetCookies, c => c.StartsWith(SessionCookie.Name + "=", StringComparison.Ordinal));
        Assert.Contains("httponly", cookie, StringComparison.OrdinalIgnoreCase);
        Assert.Contains("secure", cookie, StringComparison.OrdinalIgnoreCase);
        Assert.Contains("samesite=lax", cookie, StringComparison.OrdinalIgnoreCase);
        Assert.Contains($"max-age={(int)TimeSpan.FromDays(90).TotalSeconds}", cookie, StringComparison.OrdinalIgnoreCase);

        var me = await client.GetAsync("/me");
        Assert.Equal(HttpStatusCode.OK, me.Status);
        Assert.Contains(Admin, me.Body, StringComparison.Ordinal);
        Assert.Contains("Platform admin", me.Body, StringComparison.Ordinal);

        var signedOut = await client.PostAsync("/sign-out", new Dictionary<string, string>());
        Assert.Equal("/sign-in?signedOut=true", signedOut.RedirectTo);
        Assert.DoesNotContain(SessionCookie.Name, client.Cookies.Keys);

        Assert.Equal("/sign-in", (await client.GetAsync("/me")).RedirectTo);
    }

    [Fact]
    public async Task SomeoneWithARoleInAFoodDriveSignsInAndSeesItUntilTheyAreRemoved()
    {
        // The people page doesn't exist yet, so the role is given in the database.
        const string Staff = "pages-staff@example.org";
        await using var database = NpgsqlDataSource.Create(running.ConnectionString);
        await ExecuteAsync("INSERT INTO fooddrives.food_drives (name, slug, phase) VALUES ('Pages Test Drive', 'pages-test', 'OffSeason')");
        await ExecuteAsync("INSERT INTO fooddrives.users (email, food_drive_id) SELECT 'pages-staff@example.org', id FROM fooddrives.food_drives WHERE slug = 'pages-test'");
        await ExecuteAsync("INSERT INTO fooddrives.assignments (user_id, food_drive_id, role, staff_active) SELECT id, food_drive_id, 'Staff', true FROM fooddrives.users WHERE email = 'pages-staff@example.org'");

        using var client = new PageClient(running);
        await client.GetAsync("/sign-in");
        await client.PostAsync("/sign-in", new Dictionary<string, string> { ["email"] = Staff });
        using var mailpit = new Mailpit(running);
        var email = await mailpit.WaitForEmailToAsync(Staff, TimeSpan.FromSeconds(30), TestContext.Current.CancellationToken);
        var signedIn = await client.PostAsync(
            "/sign-in/code", new Dictionary<string, string> { ["email"] = Staff, ["code"] = DigitsPattern().Match(email.Text).Value });
        Assert.Equal("/me", signedIn.RedirectTo);

        var me = await client.GetAsync("/me");
        Assert.Contains("Pages Test Drive", me.Body, StringComparison.Ordinal);
        Assert.Contains("Call-centre staff", me.Body, StringComparison.Ordinal);
        Assert.DoesNotContain("Platform admin", me.Body, StringComparison.Ordinal);

        // Roles are read on every request (0014 D7), so removing the person shows at once.
        await ExecuteAsync("DELETE FROM fooddrives.assignments WHERE user_id = (SELECT id FROM fooddrives.users WHERE email = 'pages-staff@example.org')");
        await ExecuteAsync("DELETE FROM fooddrives.users WHERE email = 'pages-staff@example.org'");
        me = await client.GetAsync("/me");
        Assert.Equal(HttpStatusCode.OK, me.Status);
        Assert.DoesNotContain("Pages Test Drive", me.Body, StringComparison.Ordinal);
        Assert.DoesNotContain("Call-centre staff", me.Body, StringComparison.Ordinal);

        async Task ExecuteAsync(string sql)
        {
            await using var command = database.CreateCommand(sql);
            Assert.Equal(1, await command.ExecuteNonQueryAsync(TestContext.Current.CancellationToken));
        }
    }

    [Fact]
    public async Task AskingForACodeLooksTheSameWhetherOrNotTheEmailIsInvited()
    {
        // 0017 D5: the page mustn't tell who is invited.
        using var client = new PageClient(running);
        await client.GetAsync("/sign-in");
        var invited = await client.PostAsync("/sign-in", new Dictionary<string, string> { ["email"] = Invited });
        var stranger = $"stranger-{Guid.NewGuid():N}@example.org";
        var notInvited = await client.PostAsync("/sign-in", new Dictionary<string, string> { ["email"] = stranger });

        Assert.Equal(invited.Status, notInvited.Status);
        Assert.Equal(WithoutTokens(invited.Body).Replace(Invited, "EMAIL", StringComparison.Ordinal),
            WithoutTokens(notInvited.Body).Replace(stranger, "EMAIL", StringComparison.Ordinal));
    }

    [Fact]
    public async Task AFormPostedWithoutItsTokenIsRefused()
    {
        using var client = new PageClient(running);
        await client.GetAsync("/sign-in");

        var page = await client.PostAsync("/sign-in", new Dictionary<string, string> { ["email"] = "pat@example.org" }, withToken: false);

        Assert.Equal(HttpStatusCode.BadRequest, page.Status);
    }

    [Fact]
    public async Task SigningOutWithoutTheTokenIsRefused()
    {
        using var client = new PageClient(running);
        await client.GetAsync("/sign-in");

        var page = await client.PostAsync("/sign-out", new Dictionary<string, string>(), withToken: false);

        Assert.Equal(HttpStatusCode.BadRequest, page.Status);
    }

    [Theory]
    [InlineData("")]
    [InlineData("pat")]
    [InlineData("Pat <pat@example.org>")]
    [InlineData("pat@localhost")]
    public async Task SomethingThatIsntAnEmailIsSentBack(string typed)
    {
        using var client = new PageClient(running);
        await client.GetAsync("/sign-in");

        var page = await client.PostAsync("/sign-in", new Dictionary<string, string> { ["email"] = typed });

        Assert.Equal(HttpStatusCode.BadRequest, page.Status);
        Assert.Contains("doesn&#x27;t look like an email address", page.Body, StringComparison.Ordinal);
    }

    [Fact]
    public async Task NobodySignedInIsSentToSignIn()
    {
        using var client = new PageClient(running);

        Assert.Equal("/sign-in", (await client.GetAsync("/me")).RedirectTo);
    }

    [Fact]
    public async Task ADeadSessionCookieIsRemoved()
    {
        using var client = new PageClient(running);
        // A token the app never issued is refused like an expired or signed-out one.
        client.SetCookie(SessionCookie.Name, "not-a-session");

        var page = await client.GetAsync("/me");

        Assert.Equal("/sign-in", page.RedirectTo);
        Assert.Contains(client.LastSetCookies, c => c.StartsWith(SessionCookie.Name + "=;", StringComparison.Ordinal));
        Assert.DoesNotContain(SessionCookie.Name, client.Cookies.Keys);
    }

    [Fact]
    public async Task HtmxGetsTheWholePageForBoostedRequestsAndAFragmentForPartialOnes()
    {
        // 0022 D4: htmx 4 sends HX-Request-Type: full for boosted links and forms, partial
        // when it swaps part of the page.
        using var client = new PageClient(running);

        var plain = await client.GetAsync("/sign-in");
        var boosted = await client.GetAsync("/sign-in", Htmx("full"));
        var partial = await client.GetAsync("/sign-in", Htmx("partial"));

        Assert.True(plain.IsWholeDocument);
        Assert.True(boosted.IsWholeDocument);
        Assert.False(partial.IsWholeDocument);
        Assert.Contains("Email me a code", partial.Body, StringComparison.Ordinal);
        // The fragment still carries its form token.
        Assert.Contains("__RequestVerificationToken", partial.Body, StringComparison.Ordinal);
        foreach (var page in new[] { plain, boosted, partial })
        {
            Assert.Contains(PageResults.RequestTypeHeader, page.Vary);
            Assert.True(page.NoStore);
        }
    }

    private static Dictionary<string, string> Htmx(string requestType) =>
        new() { ["HX-Request"] = "true", ["HX-Request-Type"] = requestType };

    private static string OtherThan(string digits) =>
        ((int.Parse(digits, System.Globalization.CultureInfo.InvariantCulture) + 1) % 1_000_000)
        .ToString("D6", System.Globalization.CultureInfo.InvariantCulture);

    private static string WithoutTokens(string body) => TokenValuePattern().Replace(body, "TOKEN");

    [GeneratedRegex(@"\b\d{6}\b")]
    private static partial Regex DigitsPattern();

    // ASP.NET Core's form tokens (in the form fields and the htmx header) all start like this.
    [GeneratedRegex(@"CfDJ8[A-Za-z0-9_\-]+")]
    private static partial Regex TokenValuePattern();
}
