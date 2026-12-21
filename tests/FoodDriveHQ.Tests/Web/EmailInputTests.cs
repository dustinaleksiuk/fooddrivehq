using FoodDriveHQ.Web;

namespace FoodDriveHQ.Tests.Web;

public sealed class EmailInputTests
{
    [Theory]
    [InlineData("pat@example.org", "pat@example.org")]
    [InlineData("  Pat@Example.org ", "Pat@Example.org")]
    [InlineData("pat+demo@example.org", "pat+demo@example.org")]
    public void APlainAddressIsTaken(string typed, string expected)
    {
        Assert.True(EmailInput.TryParse(typed, out var email));
        Assert.Equal(expected, email);
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("   ")]
    [InlineData("pat")]
    [InlineData("pat@")]
    [InlineData("pat@localhost")]
    [InlineData("Pat <pat@example.org>")]
    [InlineData("pat@example.org, sam@example.org")]
    public void AnythingElseIsRefused(string? typed)
    {
        Assert.False(EmailInput.TryParse(typed, out _));
    }

    [Fact]
    public void AnAddressLongerThanSmtpAllowsIsRefused()
    {
        Assert.False(EmailInput.TryParse(new string('a', 250) + "@example.org", out _));
    }
}
