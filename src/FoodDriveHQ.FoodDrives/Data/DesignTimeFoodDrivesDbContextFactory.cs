using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Design;

namespace FoodDriveHQ.FoodDrives.Data;

/// <summary>
/// Lets <c>dotnet ef migrations add</c> and <c>migrations script</c> build the model without
/// starting the app. Neither command connects, so the connection string is a placeholder.
/// </summary>
internal sealed class DesignTimeFoodDrivesDbContextFactory : IDesignTimeDbContextFactory<FoodDrivesDbContext>
{
    public FoodDrivesDbContext CreateDbContext(string[] args) =>
        new(FoodDrivesModule.Configure(new DbContextOptionsBuilder<FoodDrivesDbContext>(), "Host=design-time-only").Options);
}
