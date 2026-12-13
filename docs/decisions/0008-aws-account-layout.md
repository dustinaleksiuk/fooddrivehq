# 0008: A separate AWS account for Food Drive HQ

Date: 2026-12-13. Status: accepted.

## Context

0006 puts hosting on AWS, managed with Terraform. Dustin's existing AWS account holds his
consulting business's resources and other projects, the Rails app's domain
(`yycfooddrive.org`), and the `citywidefooddrive.org` DNS zone (domain registered at
HostPapa). Terraform and the GitHub Actions role need broad rights, and AWS recommends keeping
workloads out of an organization's management account.

## Decision

- **D1: Sign-in through IAM Identity Center** (single-Region, ca-central-1), enabled in the
  existing account, which thereby became the management account of a new AWS Organization.
  Dustin signs in as his Identity Center user; the CLI uses short-lived credentials
  (`aws sso login`). No long-lived access keys.
- **D2: A member account, "Food Drive HQ" (258442726655), holds everything for this
  project.** Root email: a `cwfd-admin` alias of Dustin's mailbox (so it can
  be repointed on a handover). Terraform refuses to run against any other account.
- **D3: The `citywidefooddrive.org` zone moves into the member account.** The old zone in the
  management account is deleted once the registrar's name servers point at the new one.
- **D4: Terraform in three folders with state in S3** (`infra/bootstrap`, `infra/account`,
  `infra/demo`), so tearing down a server can never touch the zone or the state. A US$20
  monthly budget alert covers the member account.

## Consequences

- Mistakes in this project can't reach the business account's resources, and the budget
  measures only this project.
- The account can leave the organization and go with the project if the food drive takes it
  over.
- Two zones exist until the name-server change; the old one must then be deleted.
- Dustin's Identity Center user keeps admin access to the management account until the old
  zone is gone; that access is then removed, and the management account is administered
  through its root user.
