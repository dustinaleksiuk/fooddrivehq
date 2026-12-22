using System.Diagnostics.CodeAnalysis;
using System.Text;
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

    /// <summary>A slug made from a food drive's name, to suggest to whoever creates it (0024 D4):
    /// "Calgary Nord-Est 2027" gives <c>calgary-nord-est-2027</c>. Null if nothing in the name can be in one.</summary>
    public static Slug? Suggest(string? name)
    {
        var text = new StringBuilder();
        foreach (var letter in (name ?? "").ToLowerInvariant())
        {
            var plain = Plain(letter);
            if (plain.Length > 0)
            {
                text.Append(plain);
            }
            else if (letter is not ('\'' or '’') && text.Length > 0 && text[^1] != '-')
            {
                text.Append('-');
            }
        }

        text.Length = Math.Min(text.Length, MaxLength);
        return TryParse(text.ToString().Trim('-'), out var slug) ? slug : null;
    }

    public override string ToString() => Value;

    // French letters by hand rather than by Unicode normalization: the server's image runs
    // without ICU, so that could give another answer there than here.
    private static string Plain(char letter) => letter switch
    {
        (>= 'a' and <= 'z') or (>= '0' and <= '9') => letter.ToString(),
        'à' or 'â' or 'ä' => "a",
        'ç' => "c",
        'é' or 'è' or 'ê' or 'ë' => "e",
        'î' or 'ï' => "i",
        'ô' or 'ö' => "o",
        'ù' or 'û' or 'ü' => "u",
        'ÿ' => "y",
        'æ' => "ae",
        'œ' => "oe",
        _ => "",
    };

    [GeneratedRegex(Pattern, RegexOptions.CultureInvariant)]
    private static partial Regex Shape();
}
