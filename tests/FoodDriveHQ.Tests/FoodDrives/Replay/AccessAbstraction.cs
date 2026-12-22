using Npgsql;

namespace FoodDriveHQ.Tests.FoodDrives.Replay;

/// <summary>
/// The abstraction function (0013 D1, D9): reads the <c>fooddrives</c> tables into the spec's
/// state. Written in plain SQL, apart from the module's EF Core mapping, and as the database's
/// owner, so row-level security hides nothing from it.
///
/// How each spec field is read:
/// <list type="bullet">
/// <item><c>foodDrives</c>: Live if there is a row. The driver names each food drive after its
///   spec id, so the name says which one it is.</item>
/// <item><c>slugs</c>: <c>food_drives.slug</c>.</item>
/// <item><c>phases</c>: OffSeason if <c>phase</c> is; Upcoming, Open and Closed are all the spec's InEvent.</item>
/// <item><c>assignments</c>: the rows of <c>assignments</c>, and one PlatformAdmin per row of <c>platform_admins</c>.</item>
/// <item><c>inactiveStaff</c>: Staff rows whose <c>staff_active</c> is false.</item>
/// </list>
/// Also every row of <c>users</c> with its food drive (see <see cref="AccessSpecState"/>).
/// Spec users are names ("pat"); the app's are those names at example.org.
/// </summary>
internal static class AccessAbstraction
{
    public const string Domain = "@example.org";

    public static async Task<AccessSpecState> ReadAsync(FoodDrivesTestServices app, CancellationToken cancellationToken)
    {
        // One batch, so reading the state after every step is one round trip.
        await using var batch = app.DataSource.CreateBatch();
        foreach (var sql in new[]
        {
            """
                SELECT name || ' ' || slug || ' ' || CASE phase WHEN 'OffSeason' THEN 'OffSeason' ELSE 'InEvent' END
                FROM fooddrives.food_drives
                """,
            $"""
                SELECT replace(u.email, '{Domain}', '') || ' ' || a.role || ' ' || d.name
                FROM fooddrives.assignments a
                JOIN fooddrives.users u ON u.id = a.user_id
                JOIN fooddrives.food_drives d ON d.id = a.food_drive_id
                UNION ALL
                SELECT replace(u.email, '{Domain}', '') || ' PlatformAdmin'
                FROM fooddrives.platform_admins p JOIN fooddrives.users u ON u.id = p.user_id
                """,
            $"""
                SELECT replace(u.email, '{Domain}', '') || ' ' || d.name
                FROM fooddrives.assignments a
                JOIN fooddrives.users u ON u.id = a.user_id
                JOIN fooddrives.food_drives d ON d.id = a.food_drive_id
                WHERE a.role = 'Staff' AND NOT a.staff_active
                """,
            $"""
                SELECT replace(u.email, '{Domain}', '') || ' ' || coalesce(d.name, '-')
                FROM fooddrives.users u LEFT JOIN fooddrives.food_drives d ON d.id = u.food_drive_id
                """,
        })
        {
            batch.BatchCommands.Add(new NpgsqlBatchCommand(sql));
        }

        var results = new List<List<string>>();
        await using var reader = await batch.ExecuteReaderAsync(cancellationToken);
        do
        {
            var values = new List<string>();
            while (await reader.ReadAsync(cancellationToken))
            {
                values.Add(reader.GetString(0));
            }

            results.Add(values);
        }
        while (await reader.NextResultAsync(cancellationToken));

        return new AccessSpecState(FoodDrives: results[0], Assignments: results[1], InactiveStaff: results[2], Users: results[3]);
    }
}
