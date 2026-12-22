using System.Net;
using System.Text.RegularExpressions;

namespace FoodDriveHQ.Tests.Web;

/// <summary>
/// The pages for food drives and their people over plain HTTP: what each answer is, and who gets
/// none (0024 D3-D5, 0025). The rules themselves are the module's, checked by its trace replay;
/// using the pages in a browser is <see cref="PeopleInBrowserTests"/>.
/// </summary>
public sealed partial class PeoplePagesTests(RunningApp running)
{
    private const string Admin = "people@example.org";
    private const string Olive = "people-olive@example.org";
    private const string Ann = "people-ann@example.org";

    [Fact]
    public async Task APlatformAdminAndAFoodDriveAdminManageFoodDrivesAndPeople()
    {
        using var client = new PageClient(running);
        await client.SignInAsync(Admin);
        Assert.Contains("href=\"/food-drives\"", (await client.GetAsync("/me")).Body, StringComparison.Ordinal);
        await client.GetAsync("/food-drives");

        // Without a web address, one is suggested and nothing is created yet.
        var suggested = await CreateAsync("People Test Nord-Été", "");
        Assert.Equal(HttpStatusCode.OK, suggested.Status);
        Assert.Contains("value=\"people-test-nord-ete\"", suggested.Body, StringComparison.Ordinal);
        Assert.Equal(HttpStatusCode.NotFound, (await client.GetAsync("/d/people-test-nord-ete/people")).Status);
        await client.GetAsync("/food-drives");

        AssertRefused(await CreateAsync(" ", "people-test"), HttpStatusCode.BadRequest, "Give the food drive a name");
        AssertRefused(await CreateAsync(new string('x', 101), "people-test"), HttpStatusCode.BadRequest, "Give the food drive a name");
        AssertRefused(await CreateAsync("People Test", "People Test"), HttpStatusCode.BadRequest, "only lower-case letters");
        AssertRefused(await CreateAsync("食物", ""), HttpStatusCode.BadRequest, "Type one");
        Assert.Equal("/d/people-test/people", (await CreateAsync("People Test", "people-test")).RedirectTo);
        AssertRefused(await CreateAsync("Another", "people-test"), HttpStatusCode.Conflict, "Another food drive has that web address");
        Assert.Equal("/d/people-other/people", (await CreateAsync("People Other", "people-other")).RedirectTo);
        Assert.Contains("href=\"/d/people-test/people\"", (await client.GetAsync("/food-drives")).Body, StringComparison.Ordinal);

        const string People = "/d/people-test/people";
        Assert.Contains("Nobody has a role here yet", (await client.GetAsync(People)).Body, StringComparison.Ordinal);

        AssertRefused(await AddAsync(client, People, "olive", "FoodDriveAdmin"), HttpStatusCode.BadRequest, "look like an email address");
        AssertRefused(await AddAsync(client, People, Olive, ""), HttpStatusCode.BadRequest, "Choose a role");
        // A role is named, not numbered.
        AssertRefused(await AddAsync(client, People, Olive, "0"), HttpStatusCode.BadRequest, "Choose a role");
        Assert.Equal(People, (await AddAsync(client, People, Olive, "FoodDriveAdmin")).RedirectTo);
        AssertRefused(await AddAsync(client, "/d/people-other/people", Olive, "Staff"), HttpStatusCode.Conflict, "belongs to another food drive");

        using var olive = new PageClient(running);
        await olive.SignInAsync(Olive);
        Assert.Contains($"href=\"{People}\"", (await olive.GetAsync("/me")).Body, StringComparison.Ordinal);
        await olive.GetAsync(People);

        // An unknown food drive, one they have no role in, and the platform's list: one answer (0024 D5).
        var unknown = await olive.GetAsync("/d/people-nowhere/people");
        Assert.Equal(HttpStatusCode.NotFound, unknown.Status);
        foreach (var path in new[] { "/d/people-other/people", "/d/Not_A_Slug/people", "/d/people-other/people/1/remove", "/food-drives" })
        {
            var page = await olive.GetAsync(path);
            Assert.Equal(HttpStatusCode.NotFound, page.Status);
            Assert.Equal(WithoutTokens(unknown.Body), WithoutTokens(page.Body));
        }

        Assert.Equal(HttpStatusCode.NotFound, (await AddAsync(olive, "/d/people-other/people", Ann, "Staff")).Status);
        Assert.Equal(HttpStatusCode.NotFound,
            (await olive.PostAsync("/food-drives", new Dictionary<string, string> { ["name"] = "Mine", ["slug"] = "people-mine" })).Status);
        Assert.DoesNotContain(Ann, (await client.GetAsync("/d/people-other/people")).Body, StringComparison.Ordinal);

        // Olive runs their own.
        AssertRefused(await PostAsync(olive, "/remove", Olive), HttpStatusCode.Conflict, "only food drive admin");
        Assert.Equal(People, (await AddAsync(olive, People, Ann, "Staff")).RedirectTo);
        AssertRefused(await PostAsync(olive, "/remove-role", Ann, ("role", "Staff")), HttpStatusCode.Conflict, "only role");
        Assert.Equal(People, (await PostAsync(olive, "/staff-active", Ann, ("active", "false"))).RedirectTo);
        Assert.Contains("Call-centre staff (switched off)", (await olive.GetAsync(People)).Body, StringComparison.Ordinal);
        Assert.Equal(People, (await AddAsync(olive, People, Ann, "FoodDriveAdmin")).RedirectTo);
        Assert.Equal(People, (await PostAsync(olive, "/remove-role", Ann, ("role", "Staff"))).RedirectTo);
        AssertRefused(await PostAsync(olive, "/staff-active", Ann, ("active", "true")), HttpStatusCode.Conflict, "any more");
        Assert.DoesNotContain("(switched off)", (await olive.GetAsync(People)).Body, StringComparison.Ordinal);

        // With another admin there, Olive may step down. They then see nobody, and have no link to try.
        Assert.Equal(People, (await AddAsync(client, People, Olive, "FoodDriveViewer")).RedirectTo);
        Assert.Equal("/me", (await PostAsync(olive, "/remove-role", Olive, ("role", "FoodDriveAdmin"))).RedirectTo);
        Assert.DoesNotContain(People, (await olive.GetAsync("/me")).Body, StringComparison.Ordinal);
        Assert.Equal(HttpStatusCode.NotFound, (await olive.GetAsync(People)).Status);

        // Removing asks first; asking changes nothing.
        var list = await client.GetAsync(People);
        var ask = RemoveLinkPattern().Matches(list.Body).Select(m => m.Value).First();
        var confirm = await client.GetAsync(ask);
        Assert.Contains("will lose", confirm.Body, StringComparison.Ordinal);
        Assert.Contains(Ann, confirm.Body, StringComparison.Ordinal);
        Assert.Contains(Ann, (await client.GetAsync(People)).Body, StringComparison.Ordinal);
        Assert.Equal(People, (await PostAsync(client, "/remove", Ann)).RedirectTo);
        Assert.DoesNotContain(Ann, (await client.GetAsync(People)).Body, StringComparison.Ordinal);
        Assert.Equal(HttpStatusCode.NotFound, (await client.GetAsync(ask)).Status);

        Task<Page> CreateAsync(string name, string slug) =>
            client.PostAsync("/food-drives", new Dictionary<string, string> { ["name"] = name, ["slug"] = slug });

        static Task<Page> PostAsync(PageClient who, string action, string email, params (string Name, string Value)[] fields)
        {
            var form = fields.ToDictionary(f => f.Name, f => f.Value);
            form["email"] = email;
            return who.PostAsync(People + action, form);
        }
    }

    [Theory]
    [InlineData("/food-drives")]
    [InlineData("/d/people-anything/people")]
    [InlineData("/d/people-anything/people/1/remove")]
    public async Task NobodySignedInIsSentToSignIn(string path)
    {
        using var client = new PageClient(running);

        Assert.Equal("/sign-in", (await client.GetAsync(path)).RedirectTo);
    }

    [Theory]
    [InlineData("/food-drives")]
    [InlineData("/d/people-anything/people")]
    [InlineData("/d/people-anything/people/remove-role")]
    [InlineData("/d/people-anything/people/staff-active")]
    [InlineData("/d/people-anything/people/remove")]
    public async Task ChangesNeedAFormTokenAndSomeoneSignedIn(string path)
    {
        using var client = new PageClient(running);
        await client.GetAsync("/sign-in");
        var fields = new Dictionary<string, string> { ["email"] = Ann, ["active"] = "true" };

        Assert.Equal(HttpStatusCode.BadRequest, (await client.PostAsync(path, fields, withToken: false)).Status);
        Assert.Equal("/sign-in", (await client.PostAsync(path, fields)).RedirectTo);
    }

    private static Task<Page> AddAsync(PageClient who, string people, string email, string role) =>
        who.PostAsync(people, new Dictionary<string, string> { ["email"] = email, ["role"] = role });

    private static void AssertRefused(Page page, HttpStatusCode status, string because)
    {
        Assert.Equal(status, page.Status);
        Assert.Contains(because, WebUtility.HtmlDecode(page.Body), StringComparison.Ordinal);
    }

    private static string WithoutTokens(string body) => TokenValuePattern().Replace(body, "TOKEN");

    [GeneratedRegex(@"CfDJ8[A-Za-z0-9_\-]+")]
    private static partial Regex TokenValuePattern();

    [GeneratedRegex(@"/d/people-test/people/\d+/remove")]
    private static partial Regex RemoveLinkPattern();
}
