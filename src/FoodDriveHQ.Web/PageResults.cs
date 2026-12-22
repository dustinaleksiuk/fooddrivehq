using FoodDriveHQ.Web.Pages;
using Microsoft.AspNetCore.Antiforgery;
using Microsoft.AspNetCore.Components;
using Microsoft.AspNetCore.Http.HttpResults;
using Microsoft.Net.Http.Headers;

namespace FoodDriveHQ.Web;

/// <summary>
/// How an endpoint shows a page (0022 D1, D4): the page component inside <see cref="Shell"/>,
/// or, when htmx asks to swap only part of the page, the page component alone.
/// </summary>
internal static class PageResults
{
    /// <summary>htmx 4 sends <c>partial</c> when it will swap the response into part of the
    /// page, and <c>full</c> for boosted links and forms, which replace the whole body.</summary>
    public const string RequestTypeHeader = "HX-Request-Type";

    public static bool WantsFragment(HttpRequest request)
    {
        ArgumentNullException.ThrowIfNull(request);
        return string.Equals(request.Headers[RequestTypeHeader], "partial", StringComparison.OrdinalIgnoreCase);
    }

    /// <param name="title">The page's title, before " · Food Drive HQ".</param>
    /// <param name="parameters">The page component's parameters; null values are left out.</param>
    /// <param name="wide">Room for a list, on screens that have it.</param>
    public static RazorComponentResult Page<TPage>(
        HttpContext http, string title, IReadOnlyDictionary<string, object?>? parameters = null, int statusCode = StatusCodes.Status200OK,
        bool wide = false)
        where TPage : IComponent
    {
        ArgumentNullException.ThrowIfNull(http);
        var antiforgery = http.RequestServices.GetRequiredService<IAntiforgery>().GetAndStoreTokens(http);

        // The same URL answers with a page or a fragment, so no cache may mix them up.
        http.Response.Headers.Append(HeaderNames.Vary, RequestTypeHeader);
        // Pages hold personal details and form tokens: never stored by a browser or proxy cache.
        http.Response.Headers.CacheControl = "no-store";

        var pageParameters = (parameters ?? new Dictionary<string, object?>())
            .Where(p => p.Value is not null)
            .ToDictionary(p => p.Key, p => p.Value!);
        return new RazorComponentResult<Shell>(new Dictionary<string, object?>
        {
            [nameof(Shell.Title)] = title,
            [nameof(Shell.Page)] = typeof(TPage),
            [nameof(Shell.PageParameters)] = pageParameters,
            [nameof(Shell.Antiforgery)] = antiforgery,
            [nameof(Shell.Fragment)] = WantsFragment(http.Request),
            [nameof(Shell.Wide)] = wide,
        })
        {
            StatusCode = statusCode,
        };
    }

    /// <summary>The one answer for a page that doesn't exist and one this person may not see, so
    /// nobody learns which it is (0024 D5).</summary>
    public static RazorComponentResult NotFound(HttpContext http) =>
        Page<NotFoundPage>(http, "Not found", statusCode: StatusCodes.Status404NotFound);
}
