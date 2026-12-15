# 0009: Keep the demo's data

Date: 2026-12-14. Status: accepted 2026-12-14. Supersedes the phase 1 part of 0006 D4.

## Context

0006 D4 said the phase 1 demo needs no backups, because a seed script would rebuild its
data. Dustin wants to keep the test data built up while working on the system instead.
Stopping the instance keeps its disk, so stop and start were never the risk. The risk is a
**replacement**: Terraform builds a new instance for some changes (in the first draft, any
change to the Compose files or the boot script), and a database on the old instance's disk
goes with it. A replacement also loses Caddy's certificates, and Let's Encrypt issues at most
5 certificates a week for the same name.

## Decision

- **D1: A separate data disk.** A 10 GB encrypted EBS volume holds the Postgres data and
  Caddy's certificates. It outlives any instance, and Terraform refuses to delete it
  (`prevent_destroy`). A volume attaches only within its availability zone, so the instance
  is pinned to `ca-central-1a`.
- **D2: Server files come from S3 at every boot.** Terraform uploads the Compose file, the
  Caddyfile and the boot and backup scripts to a private bucket; the instance copies them at
  each boot. Changing them means "upload, then restart", not "new instance". The first-boot
  setup (packages, systemd units) still replaces the instance when it changes, which is now
  safe.
- **D3: A backup at every shutdown.** When the instance stops (by hand, from Actions or by
  the 4-hour timer), a `pg_dump` goes to the same bucket, kept 35 days. This also covers
  mistakes a separate disk can't, such as a bad migration. The instance may write backups
  but not delete them. A restore is tested once, before relying on the backups.
- Still demo data only: no real donor or driver data until phase 2 (0006 D3).

## Consequences

- About US$1 a month more: the volume (about US$0.88) plus a few cents of S3. Stopped, the
  demo costs about US$2.70 a month.
- Tearing down `infra/demo` with Terraform stops at the data volume and the bucket. Deleting
  the demo's data takes a deliberate edit.
- The server's Compose file uses folders under `DATA_DIR` (bind mounts) instead of Docker
  named volumes, so the data's location is explicit.
- Phase 2 backups are unchanged (0006 D4).
