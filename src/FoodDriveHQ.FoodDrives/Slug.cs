using System.Diagnostics.CodeAnalysis;
using System.Text.RegularExpressions;

namespace FoodDriveHQ.FoodDrives;

/// <summary>
/// Names a food drive in the URL, <c>/d/&lt;slug&gt;/...</c> (0024 D4): lower-case letters, digits
/// and single hyphens between them. Checking the shape is input parsing, not a rule of the spec.
/// </summary>
public sealed partial record Slug
{
    public const int MaxLength = 50;

    /// <summary>The same shape as the check constraint on <c>food_drives.slug</c>.</summary>
    internal const string Pattern = "^[a-z0-9]+(-[a-z0-9]+)*$";

    private Slug(string value) => Value = value;

    public string Value { get; }

    /// <summary>False if <paramref name="text"/> can't be a slug: then no food drive has it.</summary>
    public static bool TryParse(string? text, [NotNullWhen(true)] out Slug? slug)
    {
        // $ also matches before a final line break, which has no place in a slug.
        slug = text is { Length: > 0 and <= MaxLength } && !text.EndsWith('\n') && Shape().IsMatch(text) ? new Slug(text) : null;
        return slug is not null;
    }

    public override string ToString() => Value;

    [GeneratedRegex(Pattern, RegexOptions.CultureInvariant)]
    private static partial Regex Shape();
}
