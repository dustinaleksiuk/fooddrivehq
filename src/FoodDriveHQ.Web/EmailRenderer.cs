using Microsoft.AspNetCore.Components;
using Microsoft.AspNetCore.Components.Web;

namespace FoodDriveHQ.Web;

/// <summary>Renders an email's HTML body from a Razor component, without a web request (0022 D5).</summary>
internal sealed class EmailRenderer(IServiceProvider services, ILoggerFactory loggers)
{
    public async Task<string> RenderAsync<TEmail>(IReadOnlyDictionary<string, object?> parameters)
        where TEmail : IComponent
    {
        var renderer = new HtmlRenderer(services, loggers);
        await using (renderer.ConfigureAwait(false))
        {
            return await renderer.Dispatcher.InvokeAsync(async () =>
            {
                var output = await renderer.RenderComponentAsync<TEmail>(ParameterView.FromDictionary(parameters.ToDictionary()))
                    .ConfigureAwait(false);
                return output.ToHtmlString();
            }).ConfigureAwait(false);
        }
    }
}
