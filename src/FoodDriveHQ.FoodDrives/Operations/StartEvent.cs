using FoodDriveHQ.FoodDrives.Data;

namespace FoodDriveHQ.FoodDrives.Operations;

/// <summary>Starts the food drive's next event: Off-season to Upcoming. No role changes
/// (0010 D5). Spec: <c>StartEvent</c> (access.qnt). The event's dates come with the late-pickup
/// port (0024 D9).</summary>
public sealed class StartEvent
{
    private readonly Requests requests;

    internal StartEvent(Requests requests) => this.requests = requests;

    public Task<Outcome> HandleAsync(string actorEmail, Slug foodDrive, CancellationToken cancellationToken) =>
        requests.ChangeAsync(actorEmail, foodDrive, actor => actor.Governs, (_, drive) =>
        {
            if (drive.Phase != Phase.OffSeason)
            {
                return Task.FromResult<RefusalReason?>(RefusalReason.EventAlreadyStarted);
            }

            drive.Phase = Phase.Upcoming;
            return Task.FromResult<RefusalReason?>(null);
        }, cancellationToken);
}
