namespace FoodDriveHQ.FoodDrives.Operations;

/// <summary>May this person work in the food drive's call centre? Spec: <c>UseCallCentre</c>
/// (access.qnt; 0005 D12). The call centre itself is the late-pickup module's.</summary>
public sealed class UseCallCentre
{
    private readonly Requests requests;

    internal UseCallCentre(Requests requests) => this.requests = requests;

    public Task<Outcome> HandleAsync(string actorEmail, Slug foodDrive, CancellationToken cancellationToken) =>
        requests.CheckAsync(actorEmail, foodDrive, actor => actor.MayUseCallCentre, cancellationToken);
}
