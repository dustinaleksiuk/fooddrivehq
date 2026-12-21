using System.Net.Http.Json;
using System.Text.Json;

namespace FoodDriveHQ.Tests;

/// <summary>Reads the emails Mailpit caught, through its API (https://mailpit.axllent.org/docs/api-v1/).</summary>
internal sealed class Mailpit(RunningApp running) : IDisposable
{
    private readonly HttpClient http = new() { BaseAddress = running.App.GetEndpoint("mailpit", "http") };

    public Uri Smtp => running.App.GetEndpoint("mailpit", "smtp");

    /// <summary>The first email to <paramref name="address"/>, waiting up to <paramref name="timeout"/> for it.</summary>
    public async Task<CaughtEmail> WaitForEmailToAsync(string address, TimeSpan timeout, CancellationToken cancellationToken)
    {
        var deadline = DateTimeOffset.UtcNow + timeout;
        while (true)
        {
            var found = await http.GetFromJsonAsync<JsonElement>(
                $"api/v1/search?query={Uri.EscapeDataString($"to:\"{address}\"")}", cancellationToken);
            var messages = found.GetProperty("messages");
            if (messages.GetArrayLength() > 0)
            {
                var id = messages[0].GetProperty("ID").GetString();
                var message = await http.GetFromJsonAsync<JsonElement>($"api/v1/message/{id}", cancellationToken);
                return new CaughtEmail(
                    message.GetProperty("From").GetProperty("Address").GetString()!,
                    message.GetProperty("Subject").GetString()!,
                    message.GetProperty("Text").GetString()!,
                    message.GetProperty("HTML").GetString() ?? "",
                    messages.GetArrayLength());
            }

            if (DateTimeOffset.UtcNow > deadline)
            {
                throw new TimeoutException($"No email to {address} reached Mailpit within {timeout}.");
            }

            await Task.Delay(TimeSpan.FromMilliseconds(250), cancellationToken);
        }
    }

    public void Dispose() => http.Dispose();
}

/// <param name="Html">The HTML part; empty for a text-only email.</param>
/// <param name="Count">How many emails to that address Mailpit had.</param>
internal sealed record CaughtEmail(string From, string Subject, string Text, string Html, int Count);
