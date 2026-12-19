using FoodDriveHQ.SignIn;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.Options;

namespace FoodDriveHQ.Tests.SignIn;

public class SignInOptionsTests
{
    private static SignInOptions Load(Dictionary<string, string?> settings)
    {
        var configuration = new ConfigurationBuilder().AddInMemoryCollection(settings).Build();
        using var provider = new ServiceCollection().AddSignInModule(configuration).BuildServiceProvider();
        return provider.GetRequiredService<IOptions<SignInOptions>>().Value;
    }

    [Fact]
    public void DefaultsAreTheLimitsDecidedIn0017()
    {
        var options = Load([]);

        Assert.Equal(TimeSpan.FromMinutes(10), options.CodeLifetime);          // D1
        Assert.Equal(5, options.MaxWrongTries);                                // D2
        Assert.Equal(5, options.MaxCodeRequestsPerEmail);                      // D4
        Assert.Equal(20, options.MaxCodeRequestsPerIpAddress);                 // D4
        Assert.Equal(TimeSpan.FromHours(1), options.CodeRequestWindow);        // D4
        Assert.Equal(TimeSpan.FromDays(90), options.SessionIdleTimeout);       // D7
    }

    [Fact]
    public void ConfigurationOverridesTheDefaults()
    {
        // The values of the spec's small instance (signin_small), as the trace replay will set them.
        var options = Load(new()
        {
            ["SignIn:MaxWrongTries"] = "3",
            ["SignIn:MaxCodeRequestsPerEmail"] = "3",
            ["SignIn:CodeLifetime"] = "00:10:00",
        });

        Assert.Equal(3, options.MaxWrongTries);
        Assert.Equal(3, options.MaxCodeRequestsPerEmail);
        Assert.Equal(TimeSpan.FromMinutes(10), options.CodeLifetime);
    }

    [Theory]
    [InlineData("SignIn:CodeLifetime", "00:00:00")]
    [InlineData("SignIn:MaxWrongTries", "0")]
    [InlineData("SignIn:MaxCodeRequestsPerEmail", "0")]
    [InlineData("SignIn:MaxCodeRequestsPerIpAddress", "-1")]
    [InlineData("SignIn:CodeRequestWindow", "-01:00:00")]
    [InlineData("SignIn:SessionIdleTimeout", "00:00:00")]
    public void ASettingThatSwitchesARuleOffIsRefused(string setting, string value)
    {
        var failure = Assert.Throws<OptionsValidationException>(() => Load(new() { [setting] = value }));

        Assert.Contains(setting, failure.Message, StringComparison.Ordinal);
    }
}
