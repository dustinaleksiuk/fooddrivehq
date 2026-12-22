namespace FoodDriveHQ.FoodDrives;

/// <summary>A role held on a whole food drive: the spec's roles whose scope is
/// <c>FoodDriveScope</c>. Platform admin isn't one: it belongs to no food drive (0024 D2).</summary>
public enum FoodDriveRole
{
    /// <summary>Runs the food drive: everything in it.</summary>
    FoodDriveAdmin,

    /// <summary>Sees its stats, and nothing else.</summary>
    FoodDriveViewer,

    /// <summary>Call-centre staff; can be switched off and on (0005 D12).</summary>
    Staff,
}
