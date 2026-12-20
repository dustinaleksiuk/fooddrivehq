using Npgsql;

namespace FoodDriveHQ.Tests.SignIn.Replay;

/// <summary>
/// The abstraction function (0013 D1, D9): reads the <c>signin</c> tables and the fakes into the
/// spec's state. Written in plain SQL, apart from the module's EF Core mapping, so a mistake
/// there isn't repeated here.
///
/// How each spec field is read:
/// <list type="bullet">
/// <item><c>now</c>: minutes since the test clock's start.</item>
/// <item><c>invited</c>: the fake invitations (Access's answer; the spec's <c>setInvited</c> changes it).</item>
/// <item><c>codes</c>, <c>nextCode</c>: every row of <c>signin.codes</c> in id order; the spec's
///   code ids count up from 0 in the order codes are issued, and so do the rows.</item>
/// <item><c>requests</c>: <c>signin.code_requests</c> per email, oldest first. Like the spec, the
///   module drops an email's requests older than the window when it counts a new one.</item>
/// <item><c>outbox</c>: the code emails the module queued, each tied to the code with its digits.</item>
/// <item><c>sessions</c>, <c>nextSession</c>: every row of <c>signin.sessions</c> in id order;
///   <c>ended</c> is <c>ended_at</c> being set.</item>
/// </list>
/// Spec emails are names ("pat"); the app's are those names at example.org.
/// </summary>
internal static class SignInAbstraction
{
    public const string Domain = "@example.org";

    public static string ToApp(string specEmail) => specEmail + Domain;

    public static async Task<SignInSpecState> ReadAsync(
        SignInTestServices app, IEnumerable<string> specEmails, CancellationToken cancellationToken)
    {
        var codes = new List<(SignInSpecState.Code Code, string Digits)>();
        await using (var command = app.DataSource.CreateCommand(
            "SELECT email, issued_at, tries, status, digits FROM signin.codes ORDER BY id"))
        await using (var reader = await command.ExecuteReaderAsync(cancellationToken))
        {
            while (await reader.ReadAsync(cancellationToken))
            {
                codes.Add((new SignInSpecState.Code(
                    ToSpec(reader.GetString(0)), Minutes(reader.GetFieldValue<DateTimeOffset>(1)),
                    reader.GetInt32(2), reader.GetString(3)), reader.GetString(4)));
            }
        }

        var requests = specEmails.ToDictionary(e => e, _ => new List<long>());
        await using (var command = app.DataSource.CreateCommand(
            "SELECT email, requested_at FROM signin.code_requests ORDER BY requested_at, id"))
        await using (var reader = await command.ExecuteReaderAsync(cancellationToken))
        {
            while (await reader.ReadAsync(cancellationToken))
            {
                var email = ToSpec(reader.GetString(0));
                if (!requests.TryGetValue(email, out var list))
                {
                    requests[email] = list = [];
                }

                list.Add(Minutes(reader.GetFieldValue<DateTimeOffset>(1)));
            }
        }

        var sessions = new List<SignInSpecState.Session>();
        await using (var command = app.DataSource.CreateCommand(
            "SELECT email, last_used_at, ended_at IS NOT NULL FROM signin.sessions ORDER BY id"))
        await using (var reader = await command.ExecuteReaderAsync(cancellationToken))
        {
            while (await reader.ReadAsync(cancellationToken))
            {
                sessions.Add(new SignInSpecState.Session(
                    ToSpec(reader.GetString(0)), Minutes(reader.GetFieldValue<DateTimeOffset>(1)), reader.GetBoolean(2)));
            }
        }

        // A queued email whose digits match no code shows as code -1, which the spec never has.
        var outbox = app.Outbox.Queued.Select(m => new SignInSpecState.Message(
            codes.FindIndex(c => c.Digits == m.Digits), ToSpec(m.To), Minutes(m.ExpiresAt))).ToList();

        return new SignInSpecState(
            Minutes(app.Time.Now),
            [.. app.Invited.Emails.Select(ToSpec)],
            codes.Select((c, i) => (c.Code, i)).ToDictionary(x => (long)x.i, x => x.Code),
            codes.Count,
            requests.ToDictionary(kv => kv.Key, kv => (IReadOnlyList<long>)kv.Value),
            outbox,
            sessions.Select((s, i) => (s, i)).ToDictionary(x => (long)x.i, x => x.s),
            sessions.Count);
    }

    /// <summary>The digits of the spec's code <paramref name="specCodeId"/>: the row at that place in id order.</summary>
    public static async Task<string> DigitsOfAsync(SignInTestServices app, long specCodeId, CancellationToken cancellationToken)
    {
        await using var command = app.DataSource.CreateCommand("SELECT digits FROM signin.codes ORDER BY id OFFSET $1 LIMIT 1");
        command.Parameters.Add(new NpgsqlParameter { Value = specCodeId });
        return (string?)await command.ExecuteScalarAsync(cancellationToken)
            ?? throw new InvalidOperationException($"The app has no code {specCodeId}.");
    }

    private static string ToSpec(string appEmail) =>
        appEmail.EndsWith(Domain, StringComparison.Ordinal) ? appEmail[..^Domain.Length] : appEmail;

    // Spec time is whole minutes; anything else shows as a negative number, which the spec never has.
    private static long Minutes(DateTimeOffset at)
    {
        var minutes = (at - SignInTestServices.Start).TotalMinutes;
        return minutes == Math.Floor(minutes) ? (long)minutes : -1;
    }
}
