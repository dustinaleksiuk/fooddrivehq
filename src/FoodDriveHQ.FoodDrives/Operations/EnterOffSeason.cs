using FoodDriveHQ.FoodDrives.Data;

namespace FoodDriveHQ.FoodDrives.Operations;

/// <summary>
/// Ends the event. Spec: <c>EnterOffSeason</c>, by hand, and <c>offSeasonByDate</c>, when its date
/// arrives (access.qnt; 0004). Ending driver links, and telling the other modules (0024 D1),
/// come with drivers and with the first module that has something to do.
/// </summary>
public sealed class EnterOffSeason
{
    private readonly Requests requests;

    internal EnterOffSeason(Requests requests) => this.requests = requests;

    public Task<Outcome> HandleAsync(string actorEmail, Slug foodDrive, CancellationToken cancellationToken) =>
        requests.ChangeAsync(actorEmail, foodDrive, actor => actor.Governs, (_, drive) =>
            Task.FromResult<RefusalReason?>(Enter(drive) ? null : RefusalReason.NoEventRunning), cancellationToken);

    /// <summary>The system's own step. Nothing calls it yet: events and their dates arrive with
    /// the late-pickup port (0024 D9).</summary>
    /// <returns>False, with nothing changed, if no event is running.</returns>
    internal Task<bool> HandleByDateAsync(long foodDriveId, CancellationToken cancellationToken) =>
        requests.SystemStepAsync(foodDriveId, Enter, cancellationToken);

    private static bool Enter(FoodDrive drive)
    {
        if (drive.Phase == Phase.OffSeason)
        {
            return false;
        }

        drive.Phase = Phase.OffSeason;
        return true;
    }
}
