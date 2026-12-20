using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Design;

namespace FoodDriveHQ.Messaging.Data;

/// <summary>
/// Lets <c>dotnet ef migrations add</c> and <c>migrations script</c> build the model without
/// starting the app. Neither command connects, so the connection string is a placeholder.
/// </summary>
internal sealed class DesignTimeMessagingDbContextFactory : IDesignTimeDbContextFactory<MessagingDbContext>
{
    public MessagingDbContext CreateDbContext(string[] args) =>
        new(MessagingModule.Configure(new DbContextOptionsBuilder<MessagingDbContext>(), "Host=design-time-only").Options);
}
