namespace FoodDriveHQ.Tests.Messaging.Replay;

/// <summary>
/// The abstraction function (0013 D1, D9): reads the <c>messaging</c> tables, the driver's worker
/// memories and the fake provider into the spec's state. Plain SQL, apart from the module's
/// EF Core mapping, so a mistake there isn't repeated here.
///
/// How each spec field is read:
/// <list type="bullet">
/// <item><c>outbox</c>: one row of <c>messaging.messages</c> per requested message, found through
///   the driver's map from spec ids to the app's ids. A spec message with no row is
///   <c>NotRequested</c> (attempts 0, no expiry). <c>status</c> is the <c>status</c> column, with
///   <c>lease_token</c> inside <c>InFlight(...)</c>; <c>expiresAt</c> is <c>expires_at</c> in whole
///   days since the test clock's start. A row the driver didn't request fails the comparison.</item>
/// <item><c>workers</c>: the driver's memory of each worker's lease, and the answer the app's send
///   returned (a worker's memory is in its process, not the database).</item>
/// <item><c>nextToken</c>: the next value of the <c>messaging.lease_tokens</c> sequence.</item>
/// <item><c>today</c>: whole days since the test clock's start.</item>
/// <item><c>deliveries</c>: the emails the fake provider actually delivered, per message.</item>
/// <item><c>lateSends</c>: messages the fake provider delivered at or after their <c>expires_at</c>.</item>
/// </list>
/// </summary>
internal static class MessagingAbstraction
{
    public static string Claimed(long message, long token) => $"Claimed({message}, {token})";

    public static string Answered(long message, long token, string answer) => $"Answered({message}, {token}, {answer})";

    public static async Task<MessagingSpecState> ReadAsync(
        MessagingTestServices app, MessagingDriver driver, MessagingInstance instance, CancellationToken cancellationToken)
    {
        var toSpec = driver.SpecIds;
        var outbox = instance.Messages.ToDictionary(m => m, _ => new MessagingSpecState.Row("NotRequested", 0, "None"));
        var expiry = new Dictionary<long, DateTimeOffset?>();

        await using (var command = app.DataSource.CreateCommand(
            "SELECT id, status, lease_token, attempts, expires_at FROM messaging.messages ORDER BY id"))
        await using (var reader = await command.ExecuteReaderAsync(cancellationToken))
        {
            while (await reader.ReadAsync(cancellationToken))
            {
                var appId = reader.GetInt64(0);
                // An unexpected row shows as message -appId, which the spec never has.
                var specId = toSpec.TryGetValue(appId, out var id) ? id : -appId;
                var status = reader.GetString(1);
                if (status == "InFlight")
                {
                    status = reader.IsDBNull(2) ? "InFlight(none)" : $"InFlight({reader.GetInt64(2)})";
                }

                var expiresAt = reader.IsDBNull(4) ? (DateTimeOffset?)null : reader.GetFieldValue<DateTimeOffset>(4);
                expiry[appId] = expiresAt;
                outbox[specId] = new MessagingSpecState.Row(
                    status, reader.GetInt32(3), expiresAt is { } at ? $"Some({Days(at)})" : "None");
            }
        }

        long nextToken;
        await using (var command = app.DataSource.CreateCommand(
            "SELECT CASE WHEN is_called THEN last_value + 1 ELSE last_value END FROM messaging.lease_tokens"))
        {
            nextToken = (long)(await command.ExecuteScalarAsync(cancellationToken))!;
        }

        var delivered = app.Sender.Deliveries;
        var deliveries = instance.Messages.ToDictionary(m => m, _ => 0L);
        foreach (var delivery in delivered)
        {
            var specId = toSpec.TryGetValue(delivery.Email.MessageId, out var id) ? id : -delivery.Email.MessageId;
            deliveries[specId] = deliveries.GetValueOrDefault(specId) + 1;
        }

        var lateSends = delivered
            .Where(d => expiry.GetValueOrDefault(d.Email.MessageId) is { } at && d.At >= at)
            .Select(d => toSpec.TryGetValue(d.Email.MessageId, out var id) ? id : -d.Email.MessageId)
            .Distinct()
            .ToList();

        return new MessagingSpecState(outbox, driver.Workers(), nextToken, Days(app.Time.Now), deliveries, lateSends);
    }

    /// <summary>The moment spec day <paramref name="day"/> starts.</summary>
    public static DateTimeOffset DayStart(long day) => MessagingTestServices.Start + TimeSpan.FromDays(day);

    // Spec time is whole days; anything else shows as a negative number, which the spec never has.
    private static long Days(DateTimeOffset at)
    {
        var days = (at - MessagingTestServices.Start).TotalDays;
        return days == Math.Floor(days) ? (long)days : -1;
    }
}
