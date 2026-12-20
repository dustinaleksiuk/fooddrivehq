using FoodDriveHQ.Messaging;
using MailKit.Security;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.Options;

namespace FoodDriveHQ.Tests.Messaging;

public class MessagingOptionsTests
{
    private static MessagingOptions Load(Dictionary<string, string?> settings)
    {
        var configuration = new ConfigurationBuilder().AddInMemoryCollection(settings).Build();
        using var provider = new ServiceCollection().AddMessagingModule(configuration).BuildServiceProvider();
        return provider.GetRequiredService<IOptions<MessagingOptions>>().Value;
    }

    [Fact]
    public void Defaults()
    {
        var options = Load([]);

        Assert.Equal(5, options.MaxAttempts);
        Assert.Equal(TimeSpan.FromMinutes(5), options.LeaseDuration);
        Assert.Equal(TimeSpan.FromSeconds(30), options.SendTimeout);
        Assert.Equal(TimeSpan.FromMinutes(1), options.RetryDelay);
        Assert.Equal(TimeSpan.FromSeconds(5), options.PollInterval);
        Assert.Null(options.Smtp.Host);
        Assert.Equal(587, options.Smtp.Port);
        Assert.Equal(SecureSocketOptions.StartTls, options.Smtp.Security);
    }

    [Fact]
    public void ConfigurationOverridesTheDefaults()
    {
        // As Aspire sets them for Mailpit.
        var options = Load(new()
        {
            ["Messaging:MaxAttempts"] = "3",
            ["Messaging:Smtp:Host"] = "localhost",
            ["Messaging:Smtp:Port"] = "1025",
            ["Messaging:Smtp:Security"] = "None",
        });

        Assert.Equal(3, options.MaxAttempts);
        Assert.Equal("localhost", options.Smtp.Host);
        Assert.Equal(1025, options.Smtp.Port);
        Assert.Equal(SecureSocketOptions.None, options.Smtp.Security);
    }

    [Theory]
    [InlineData("Messaging:MaxAttempts", "0")]
    [InlineData("Messaging:SendTimeout", "00:00:00")]
    [InlineData("Messaging:LeaseDuration", "00:00:30")]   // not longer than the send timeout (0012)
    [InlineData("Messaging:RetryDelay", "-00:00:01")]
    [InlineData("Messaging:PollInterval", "00:00:00")]
    [InlineData("Messaging:FromAddress", "not an address")]
    [InlineData("Messaging:Smtp:Port", "0")]
    public void SettingsThatBreakARuleAreRefused(string setting, string value)
    {
        var failure = Assert.Throws<OptionsValidationException>(() => Load(new() { [setting] = value }));

        Assert.Contains(setting.Split(':')[^1], failure.Message, StringComparison.Ordinal);
    }
}
