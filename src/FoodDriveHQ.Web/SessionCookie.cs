namespace FoodDriveHQ.Web;

/// <summary>
/// The session cookie (0017 D7): the session's token, HttpOnly, Secure, SameSite=Lax. It lasts
/// as long as the session can go unused, and each use renews both. Browsers treat
/// http://localhost as secure, so local development over HTTP keeps it too.
/// </summary>
internal static class SessionCookie
{
    public const string Name = "fdhq_session";

    public static string? Read(HttpContext http)
    {
        ArgumentNullException.ThrowIfNull(http);
        var token = http.Request.Cookies[Name];
        return string.IsNullOrEmpty(token) ? null : token;
    }

    public static void Write(HttpContext http, string token, TimeSpan lifetime)
    {
        ArgumentNullException.ThrowIfNull(http);
        http.Response.Cookies.Append(Name, token, Options(lifetime));
    }

    public static void Delete(HttpContext http)
    {
        ArgumentNullException.ThrowIfNull(http);
        http.Response.Cookies.Delete(Name, Options(null));
    }

    private static CookieOptions Options(TimeSpan? lifetime) => new()
    {
        HttpOnly = true,
        Secure = true,
        SameSite = SameSiteMode.Lax,
        Path = "/",
        MaxAge = lifetime,
        IsEssential = true,
    };
}
