# FoodDriveHQ web app image (decision 0006). Multi-arch: CI builds linux/arm64 for the t4g EC2 demo.
#
# The SDK stage runs on the build machine's own platform and cross-publishes for the target,
# so an arm64 build on an amd64 machine does not run the .NET SDK under emulation. (CI builds
# on a native arm64 runner, so it can also run the image in its smoke test.)
# Works with BuildKit (sets BUILDPLATFORM/TARGETARCH) and with the legacy builder (both empty).

FROM --platform=$BUILDPLATFORM mcr.microsoft.com/dotnet/sdk:11.0 AS build
ARG TARGETARCH
WORKDIR /src

# Restore first, from the project files only, so the layer is reused until a dependency changes.
COPY global.json Directory.Build.props Directory.Packages.props ./
COPY src/FoodDriveHQ.FoodDrives/FoodDriveHQ.FoodDrives.csproj src/FoodDriveHQ.FoodDrives/
COPY src/FoodDriveHQ.Messaging/FoodDriveHQ.Messaging.csproj src/FoodDriveHQ.Messaging/
COPY src/FoodDriveHQ.ServiceDefaults/FoodDriveHQ.ServiceDefaults.csproj src/FoodDriveHQ.ServiceDefaults/
COPY src/FoodDriveHQ.SignIn/FoodDriveHQ.SignIn.csproj src/FoodDriveHQ.SignIn/
COPY src/FoodDriveHQ.Web/FoodDriveHQ.Web.csproj src/FoodDriveHQ.Web/
RUN ARCH_ARGS=""; \
    case "$TARGETARCH" in \
      amd64) ARCH_ARGS="-a x64" ;; \
      arm64) ARCH_ARGS="-a arm64" ;; \
      "") ;; \
      *) echo "Unsupported TARGETARCH: $TARGETARCH" >&2; exit 1 ;; \
    esac; \
    dotnet restore src/FoodDriveHQ.Web/FoodDriveHQ.Web.csproj $ARCH_ARGS

COPY src/FoodDriveHQ.FoodDrives/ src/FoodDriveHQ.FoodDrives/
COPY src/FoodDriveHQ.Messaging/ src/FoodDriveHQ.Messaging/
COPY src/FoodDriveHQ.ServiceDefaults/ src/FoodDriveHQ.ServiceDefaults/
COPY src/FoodDriveHQ.SignIn/ src/FoodDriveHQ.SignIn/
COPY src/FoodDriveHQ.Web/ src/FoodDriveHQ.Web/
RUN ARCH_ARGS=""; \
    case "$TARGETARCH" in \
      amd64) ARCH_ARGS="-a x64" ;; \
      arm64) ARCH_ARGS="-a arm64" ;; \
    esac; \
    dotnet publish src/FoodDriveHQ.Web/FoodDriveHQ.Web.csproj $ARCH_ARGS \
      --no-restore -c Release -o /app /p:UseAppHost=false

# Chiseled Ubuntu: no shell or package manager, runs as the non-root "app" user by default.
FROM mcr.microsoft.com/dotnet/aspnet:11.0-resolute-chiseled AS final
WORKDIR /app
COPY --from=build /app .
ENV ASPNETCORE_HTTP_PORTS=8080
EXPOSE 8080
ENTRYPOINT ["dotnet", "FoodDriveHQ.Web.dll"]
