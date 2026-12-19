# 0020: Build and smoke-test the image on a native arm64 runner

Date: 2026-12-19. Status: accepted (2026-12-19).

## Context

The demo runs on a t4g.small (arm64) instance (0006). CI's Image job built the arm64 image on
an amd64 runner (`ubuntu-latest`). The Dockerfile cross-publishes, so the .NET SDK ran natively,
but nothing ever started the image: the demo was the first place it ran. That left these
untested before a deploy: the chiseled base image, the arm64 build, production settings
without Aspire, the Compose file and Caddyfile, the `--health-check` probe and the startup
migrations.

A smoke test that starts the image in the real Compose stack closes that gap
(`.github/scripts/smoke-test.sh`). It has to run the arm64 image somewhere. The options:

1. **Native arm64 runner** (`ubuntu-24.04-arm`). GitHub-hosted, free and unlimited for public
   repositories (generally available since August 2025; 4 CPUs, 16 GB). Private repositories
   can't use the free arm64 labels.
2. **QEMU emulation on the amd64 runner.** No new runner, but .NET under emulation is
   several times slower, and an emulator's quirks can hide or invent problems.
3. **Smoke-test an extra amd64 build** and push the arm64 one untested. Tests a different
   binary and base image from the one deployed, which defeats the purpose.

## Decision

1. The Image job runs on `ubuntu-24.04-arm` and builds the image there.
2. It smoke-tests that image in the deploy stack: first on the deployed `latest`, then
   upgraded to the new build on the same database.
3. It pushes the exact image it tested, never a rebuild. Nothing is pushed if the smoke
   test fails.
4. The other jobs stay on `ubuntu-latest`.

## Consequences

- An image that doesn't start, fails its health check, fails a migration against the deployed
  schema, or logs an error never reaches GHCR or the demo. The first PR's run took 19 s for the
  smoke test and 92 s for the whole Image job (cache-cold), well inside the Specs job's
  11 minutes, so CI is no slower overall.
- **The repository must stay public** for this runner to be free and available. If it ever
  goes private, the Image job fails until it moves to a paid arm64 runner or to option 2.
- The image stays arm64-only. Phase 2 (Lightsail) settles its own architecture (0006); if
  that's amd64, revisit this record.
- The upgrade check matters once a pull request adds a migration. Until then the deployed and
  new images share their migrations. Decision 0018 (migrations as a deploy step) will change
  how the smoke test runs migrations.
