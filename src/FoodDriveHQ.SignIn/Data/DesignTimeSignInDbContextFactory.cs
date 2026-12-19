using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Design;

namespace FoodDriveHQ.SignIn.Data;

/// <summary>
/// Lets <c>dotnet ef migrations add</c> and <c>migrations script</c> build the model without
/// starting the app. Neither command connects, so the connection string is a placeholder.
/// </summary>
internal sealed class DesignTimeSignInDbContextFactory : IDesignTimeDbContextFactory<SignInDbContext>
{
    public SignInDbContext CreateDbContext(string[] args) =>
        new(SignInModule.Configure(new DbContextOptionsBuilder<SignInDbContext>(), "Host=design-time-only").Options);
}
