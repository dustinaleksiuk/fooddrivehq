namespace FoodDriveHQ.FoodDrives.Operations;

/// <summary>May this person see the food drive's stats? Spec: <c>ViewStats</c> (access.qnt;
/// 0010 D7). The stats themselves belong to the modules that count them.</summary>
public sealed class ViewStats
{
    private readonly Requests requests;

    internal ViewStats(Requests requests) => this.requests = requests;

    public Task<Outcome> HandleAsync(string actorEmail, Slug foodDrive, CancellationToken cancellationToken) =>
        requests.CheckAsync(actorEmail, foodDrive, actor => actor.MayViewStats, cancellationToken);
}
