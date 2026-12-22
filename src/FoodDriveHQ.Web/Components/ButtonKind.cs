namespace FoodDriveHQ.Web.Components;

/// <summary>How much a <see cref="Button"/> stands out.</summary>
public enum ButtonKind
{
    /// <summary>The page's main action.</summary>
    Primary,

    /// <summary>Another action beside it.</summary>
    Secondary,

    /// <summary>Looks like a link.</summary>
    Link,

    /// <summary>Does something that can't be undone.</summary>
    Danger,
}
