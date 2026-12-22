using System.Net;
using System.Text.RegularExpressions;

namespace FoodDriveHQ.Tests.Web;

/// <summary>
/// Talks to the app's pages like a browser without JavaScript: keeps cookies, and posts forms
/// with the antiforgery token from the last page. Cookies are kept by hand, because the app's
/// cookies are Secure and .NET's cookie container won't send those over plain HTTP.
/// </summary>
internal sealed partial class PageClient(RunningApp running) : IDisposable
{
    private readonly HttpClient http = running.CreateClient();
    private readonly Dictionary<string, string> cookies = [];
    private string? formToken;

    public IReadOnlyDictionary<string, string> Cookies => cookies;

    /// <summary>The Set-Cookie headers of the last response.</summary>
    public IReadOnlyList<string> LastSetCookies { get; private set; } = [];

    public void SetCookie(string name, string value) => cookies[name] = value;

    public Task<Page> GetAsync(string path, IDictionary<string, string>? headers = null) =>
        SendAsync(new HttpRequestMessage(HttpMethod.Get, path), headers);

    /// <summary>Posts a form with the token of the last page shown, unless <paramref name="withToken"/> is false.</summary>
    public Task<Page> PostAsync(string path, IDictionary<string, string> fields, bool withToken = true)
    {
        var form = new Dictionary<string, string>(fields);
        if (withToken && formToken is not null)
        {
            form["__RequestVerificationToken"] = formToken;
        }

        return SendAsync(new HttpRequestMessage(HttpMethod.Post, path) { Content = new FormUrlEncodedContent(form) }, null);
    }

    /// <summary>Signs in with a code from the email Mailpit caught. Once per address and test run:
    /// it takes the newest email to that address, which a second time might be the old one.</summary>
    public async Task SignInAsync(string email)
    {
        await GetAsync("/sign-in");
        await PostAsync("/sign-in", new Dictionary<string, string> { ["email"] = email });
        using var mailpit = new Mailpit(running);
        var caught = await mailpit.WaitForEmailToAsync(email, TimeSpan.FromSeconds(30), TestContext.Current.CancellationToken);
        var signedIn = await PostAsync(
            "/sign-in/code", new Dictionary<string, string> { ["email"] = email, ["code"] = DigitsPattern().Match(caught.Text).Value });
        Assert.Equal("/me", signedIn.RedirectTo);
    }

    private async Task<Page> SendAsync(HttpRequestMessage request, IDictionary<string, string>? headers)
    {
        using (request)
        {
            if (cookies.Count > 0)
            {
                request.Headers.Add("Cookie", string.Join("; ", cookies.Select(c => $"{c.Key}={c.Value}")));
            }

            foreach (var (name, value) in headers ?? new Dictionary<string, string>())
            {
                request.Headers.Add(name, value);
            }

            using var response = await http.SendAsync(request, TestContext.Current.CancellationToken);
            LastSetCookies = response.Headers.TryGetValues("Set-Cookie", out var set) ? [.. set] : [];
            foreach (var header in LastSetCookies)
            {
                var pair = header.Split(';')[0].Split('=', 2);
                var expired = header.Contains("expires=Thu, 01 Jan 1970", StringComparison.OrdinalIgnoreCase);
                if (expired || pair[1].Length == 0)
                {
                    cookies.Remove(pair[0]);
                }
                else
                {
                    cookies[pair[0]] = pair[1];
                }
            }

            var body = await response.Content.ReadAsStringAsync(TestContext.Current.CancellationToken);
            var token = TokenPattern().Match(body);
            if (token.Success)
            {
                formToken = WebUtility.HtmlDecode(token.Groups[1].Value);
            }

            return new Page(response.StatusCode, body, response.Headers.Location?.OriginalString,
                [.. response.Headers.Vary], response.Headers.CacheControl?.NoStore == true);
        }
    }

    public void Dispose() => http.Dispose();

    [GeneratedRegex("""name="__RequestVerificationToken" value="([^"]+)" """)]
    private static partial Regex TokenPattern();

    [GeneratedRegex(@"\b\d{6}\b")]
    private static partial Regex DigitsPattern();
}

internal sealed record Page(HttpStatusCode Status, string Body, string? RedirectTo, IReadOnlyList<string> Vary, bool NoStore)
{
    public bool IsWholeDocument => Body.Contains("<html", StringComparison.Ordinal);
}
