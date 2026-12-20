using System.Globalization;
using System.Text.Json;

namespace FoodDriveHQ.Tests.Conformance;

/// <summary>
/// Reads values in the Informal Trace Format that <c>quint run --out-itf</c> writes
/// (https://apalache-mc.org/docs/adr/015adr-trace.html): integers as <c>{"#bigint": "7"}</c>,
/// sets as <c>{"#set": [...]}</c>, maps as <c>{"#map": [[k, v], ...]}</c>, tuples as
/// <c>{"#tup": [...]}</c>, variants as <c>{"tag": ..., "value": ...}</c>, lists as arrays,
/// records as objects.
/// </summary>
internal static class Itf
{
    public static long Int(JsonElement e) =>
        long.Parse(e.GetProperty("#bigint").GetString()!, CultureInfo.InvariantCulture);

    public static string Str(JsonElement e) => e.GetString()!;

    public static bool Bool(JsonElement e) => e.GetBoolean();

    public static IEnumerable<JsonElement> Set(JsonElement e) => e.GetProperty("#set").EnumerateArray();

    public static IEnumerable<JsonElement> List(JsonElement e) => e.EnumerateArray();

    public static JsonElement[] Tuple(JsonElement e) => [.. e.GetProperty("#tup").EnumerateArray()];

    public static IEnumerable<(JsonElement Key, JsonElement Value)> Map(JsonElement e) =>
        e.GetProperty("#map").EnumerateArray().Select(pair => (pair[0], pair[1]));

    public static string Tag(JsonElement e) => e.GetProperty("tag").GetString()!;

    public static JsonElement Value(JsonElement e) => e.GetProperty("value");

    /// <summary>A state variable, found by its name without the module prefix
    /// (<c>signin_small::signin::s</c> is <c>s</c>).</summary>
    public static JsonElement Var(JsonElement state, string name) =>
        state.EnumerateObject().Single(p => p.Name == name || p.Name.EndsWith("::" + name, StringComparison.Ordinal)).Value;
}
