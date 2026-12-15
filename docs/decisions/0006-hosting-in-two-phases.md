# 0006: Hosting in two phases, domain and backups

Date: 2026-12-13. Status: accepted 2026-12-13. The phase 1 part of D4 is superseded by 0009.

## Context

Dustin wants to deploy early and show the app while building it. Until the rewrite looks
likely to succeed, though, it doesn't need to run all the time and should cost almost
nothing. The charity may pay for hosting later. The options we looked at:
- AWS App Runner: closed to new customers on 2026-04-30.
- Cloud Run: no custom domain mapping in the Toronto or Montreal regions, so it would need a
  paid load balancer.
- ECS Fargate + RDS + load balancer: too much for this app.
- Lightsail: a good fit for the long term, but a stopped Lightsail instance is still billed.

## Decision

- **D1: Domain.** `citywidefooddrive.org`, with DNS in Route53, which Dustin already uses.
  The demo runs at `demo.citywidefooddrive.org`. The app reads its base URL from
  configuration and never hard-codes it, so a later move to `fooddrivehq.org` means adding
  the new domain, redirecting the old one permanently, and updating the sign-in redirect
  URLs, the Twilio webhooks and the Mailjet sender domain. The product name in the code is
  FoodDriveHQ.
- **D2: Phase 1, the demo, on a stoppable EC2 instance.**
  - One t4g.small EC2 instance (ARM) in ca-central-1 runs a hand-written Docker Compose
    stack: the app, Postgres and Caddy (automatic HTTPS). CI builds an arm64 image. The
    instance size is easy to change if it proves too small.
  - Local development and integration tests use .NET Aspire (an AppHost that starts the app,
    Postgres and local stand-ins such as a mail catcher), with its dashboard for logs and
    traces. Aspire is not used to deploy: the server's Compose file is written by hand so it
    stays short and reviewable. Both use the same app image and the same Postgres version.
  - Dustin starts and stops it from GitHub Actions or the AWS console.
  - It shuts itself down after about 4 hours.
  - At boot, a script updates the Route53 record. There is no fixed IP, which AWS bills even
    while the instance is stopped.
  - Demo data only. No real donor or driver data.
- **D3: Phase 2, production, on Lightsail.** Once Dustin commits to the rewrite, the same
  image runs on a Lightsail container service in ca-central-1 with a Lightsail managed
  Postgres. Real data goes in only after that move.
- **D4: Backups start with phase 2.**
  - Lightsail's daily snapshots (kept 7 days, with point-in-time restore).
  - A nightly `pg_dump` to an encrypted S3 bucket in ca-west-1 (Calgary), kept about 35 days.
  - A restore test before real data goes in.
  - In phase 1, a seed script rebuilds the demo data, so no backups are needed.
- **D5: Repo and deploys.**
  - A public repo, `dustinaleksiuk/fooddrivehq`. Nothing in it needs hiding: no secrets
    (GitHub secret scanning and push protection guard this), no donor or driver data, and
    security never depends on the design being secret. Public images on GitHub's container
    registry also let the server pull without a token. Commits use Dustin's GitHub noreply
    address, not his work email.
  - GitHub Actions builds the image, pushes it to GitHub's container registry, and updates
    the instance if it is running. A stopped instance pulls the latest image when it starts.
  - Actions signs in to AWS through OIDC (a role it assumes), with no long-lived keys.
- **D6: Infrastructure as code.** All AWS resources are defined in code so the AI can build
  and change them, in Terraform, with its state in an S3 bucket. The AI runs `plan`;
  Dustin approves each `apply`.

## Consequences

- Phase 1 costs about US$2 a month while stopped and about US$15–20 a month if left running.
  Phase 2 costs about US$25 a month. These are estimates; confirm ca-central-1 prices before
  creating anything.
- Twilio webhooks only work while the demo instance is running.
- The move to phase 2 changes configuration and infrastructure, not the app.
