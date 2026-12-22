using FoodDriveHQ.FoodDrives;
using FoodDriveHQ.FoodDrives.Operations;

namespace FoodDriveHQ.Web;

/// <summary>What the pages call each role.</summary>
internal static class RoleNames
{
    /// <summary>Every role on a whole food drive: the value a form sends, and its name.</summary>
    public static readonly IReadOnlyList<(string Value, string Text)> Choices =
        [.. Enum.GetValues<FoodDriveRole>().Select(r => (r.ToString(), Of(r)))];

    public static string Of(FoodDriveRole role) => role switch
    {
        FoodDriveRole.FoodDriveAdmin => "Food drive admin",
        FoodDriveRole.FoodDriveViewer => "Food drive viewer",
        FoodDriveRole.Staff => "Call-centre staff",
        _ => throw new InvalidOperationException($"No name for the role {role}."),
    };

    public static string Of(HeldRole held) => held.StaffActive == false ? $"{Of(held.Role)} (switched off)" : Of(held.Role);

    /// <summary>Reads the value a form sent: exactly a role's name, never its number.</summary>
    public static FoodDriveRole? Parse(string? value)
    {
        foreach (var role in Enum.GetValues<FoodDriveRole>())
        {
            if (role.ToString() == value)
            {
                return role;
            }
        }

        return null;
    }
}
