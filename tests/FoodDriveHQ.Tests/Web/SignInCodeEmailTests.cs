using System.Text.RegularExpressions;
using FoodDriveHQ.Messaging;
using FoodDriveHQ.SignIn;
using FoodDriveHQ.SignIn.Operations;
using FoodDriveHQ.Tests.SignIn;
using FoodDriveHQ.Web;
using Microsoft.Extensions.Configuration;
using Npgsql;

namespace FoodDriveHQ.Tests.Web;

/// <summary>
/// Sign-in's code email, end to end: requested in the running app's database through the app's
/// wiring (<see cref="SignInCodeOutbox"/>), queued in the same transaction as the code, then sent
/// by the running app's outbox worker to Mailpit (0017 D10).
/// </summary>
public sealed partial class SignInCodeEmailTests(RunningApp running)
{
    private static CancellationToken Cancel => TestContext.Current.CancellationToken;

    [Fact]
    public async Task AnInvitedPersonsCodeArrivesByEmail()
    {
        var email = $"code-{Guid.NewGuid():N}@example.org";
        await using var services = Services(invited: email);

        Assert.True((await RequestCodeAsync(services, email)).IsOk);

        using var mailpit = new Mailpit(running);
        // The worker looks every 5 seconds.
        var caught = await mailpit.WaitForEmailToAsync(email, TimeSpan.FromSeconds(30), Cancel);
        Assert.Equal("Your Food Drive HQ sign-in code", caught.Subject);
        var digits = await ScalarAsync<string>($"SELECT digits FROM signin.codes WHERE email = '{email}'");
        Assert.Equal(digits, DigitsPattern().Match(caught.Text).Value);
        Assert.Contains("for 10 minutes", caught.Text, StringComparison.Ordinal);
        // And in HTML beside the text (0022 D5).
        Assert.Contains(digits, caught.Html, StringComparison.Ordinal);
        Assert.Contains("for 10 minutes", caught.Html, StringComparison.Ordinal);

        // The email expires with the code (0012 D2).
        Assert.True(await ScalarAsync<bool>(
            "SELECT m.expires_at = c.issued_at + interval '10 minutes' FROM messaging.messages m " +
            $"JOIN signin.codes c ON c.email = m.to_address WHERE m.to_address = '{email}'"));
    }

    [Fact]
    public async Task NoEmailIsQueuedForSomeoneNotInvited()
    {
        var email = $"uninvited-{Guid.NewGuid():N}@example.org";
        await using var services = Services(invited: null);

        Assert.True((await RequestCodeAsync(services, email)).IsOk);

        Assert.Equal(0, await ScalarAsync<long>($"SELECT count(*) FROM messaging.messages WHERE to_address = '{email}'"));
    }

    // The app's wiring of the two modules (Program.cs), on the running app's database, with a fake
    // invitation list. The real clock: the running app's worker sends the email.
    private ServiceProvider Services(string? invited)
    {
        var invitations = new FakeInvitedEmails();
        if (invited is not null)
        {
            invitations.Emails.Add(invited);
        }

        var configuration = new ConfigurationBuilder().Build();
        return new ServiceCollection()
            .AddLogging()
            .AddSingleton(NpgsqlDataSource.Create(running.AppConnectionString))
            .AddScoped(p => p.GetRequiredService<NpgsqlDataSource>().CreateConnection())
            .AddSignInModule(configuration)
            .AddSingleton<IInvitedEmails>(invitations)
            .AddScoped<ISignInCodeOutbox, SignInCodeOutbox>()
            .AddScoped<EmailRenderer>()
            .AddMessagingModule(configuration)
            .BuildServiceProvider(new ServiceProviderOptions { ValidateOnBuild = true, ValidateScopes = true });
    }

    private static async Task<Outcome> RequestCodeAsync(ServiceProvider services, string email)
    {
        await using var scope = services.CreateAsyncScope();
        return await scope.ServiceProvider.GetRequiredService<RequestCode>().HandleAsync(email, null, Cancel);
    }

    private async Task<T> ScalarAsync<T>(string sql)
    {
        await using var connection = new NpgsqlConnection(running.ConnectionString);
        await connection.OpenAsync(Cancel);
        await using var command = new NpgsqlCommand(sql, connection);
        return (T)(await command.ExecuteScalarAsync(Cancel))!;
    }

    [GeneratedRegex(@"\b\d{6}\b")]
    private static partial Regex DigitsPattern();
}
