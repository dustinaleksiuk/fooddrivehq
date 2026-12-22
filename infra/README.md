# infra

Terraform for the AWS side of Food Drive HQ (decision 0006). Everything runs in the
**Food Drive HQ** member account (258442726655, region `ca-central-1`); every folder refuses
to run against any other account.

| Folder | What it holds | State key |
|---|---|---|
| `bootstrap/` | The S3 bucket for Terraform state | `bootstrap/terraform.tfstate` |
| `account/` | DNS zone, budget alert, GitHub OIDC provider (step 2d) | `account/terraform.tfstate` |
| `demo/` | The EC2 demo server (step 2d) | `demo/terraform.tfstate` |

They are separate so that tearing down the demo can never touch the zone or the state.

## Running it

Sign in once per session (the session lasts 8 hours):

```bash
aws sso login --profile fooddrivehq
export AWS_PROFILE=fooddrivehq
cd infra/<folder>
terraform init
terraform plan -out=tfplan
terraform apply tfplan     # only after Dustin has approved the plan
```

The AI runs `plan`; Dustin approves each `apply`.

## Bootstrapping the state bucket (done once)

1. In `bootstrap/`, with the `backend "s3"` block commented out: `terraform init`, then
   plan and apply. State is local at this point.
2. Uncomment the backend block and run `terraform init -migrate-state`; answer yes.
   The local `terraform.tfstate` can then be deleted (it is git-ignored).

## The demo server (`demo/`)

Decisions 0006 D2 and 0009. What lives where:

| What | Where | Survives |
|---|---|---|
| Postgres data, Caddy's certificates | 10 GB volume `fooddrivehq-demo-data`, mounted at `/srv/fooddrivehq-data` | stop/start and instance replacement; Terraform refuses to delete it |
| Compose file, `database-users.sql`, Caddyfile, `boot.sh`, `backup.sh` | `s3://fooddrivehq-demo-258442726655/config/`, copied to `/opt/fooddrivehq` at every boot | everything |
| Database backups | `s3://fooddrivehq-demo-258442726655/backups/`, one per shutdown, kept 35 days | everything |
| Postgres passwords: superuser, migration user, app (0018) | Parameter Store `/fooddrivehq/demo/postgres-password`, `migrator-password`, `app-password` | everything |
| Mailjet keys, platform admins | Parameter Store `/fooddrivehq/demo/mailjet-api-key`, `mailjet-secret-key`, `platform-admins`; made by hand (below) | everything |

**Changing a server file** (`deploy/compose.yaml`, `deploy/database-users.sql`, `deploy/Caddyfile`, or the scripts in
`demo/*.tftpl`): plan and apply `demo/` (this uploads them), then restart the instance.
Changing the first-boot setup in `main.tf` (packages, systemd units) replaces the instance
instead; the data volume moves to the new one.

**The app's own settings** come from Parameter Store at every boot: `boot.sh` writes them
to `/opt/fooddrivehq/app.env`, which only the app container reads. Terraform doesn't make
these parameters, so the secrets stay out of its state and the emails out of this public
repo. Make or change them with the CLI (the leading space keeps the command out of bash's
history if `HISTCONTROL` includes `ignorespace`), then restart the demo ("Stop demo" and
"Start demo" in the Actions tab); a merge to `main` while it runs also rereads them (CI's
`update-demo` job reruns the boot service):

```bash
 aws ssm put-parameter --profile fooddrivehq --region ca-central-1 --overwrite \
   --name /fooddrivehq/demo/mailjet-api-key --type SecureString --value '<API key>'
 aws ssm put-parameter --profile fooddrivehq --region ca-central-1 --overwrite \
   --name /fooddrivehq/demo/mailjet-secret-key --type SecureString --value '<secret key>'
aws ssm put-parameter --profile fooddrivehq --region ca-central-1 --overwrite \
  --name /fooddrivehq/demo/platform-admins --type String --value 'you@example.org,other@example.org'
```

- Mailjet's API key and secret key are its SMTP user name and password (0021 D3); the app
  sends through `in-v3.mailjet.com:587` with STARTTLS, from `noreply@citywidefooddrive.org`
  (the domain's records are in `account/`). Without both keys, email is off and codes wait
  in the outbox.
- `platform-admins`: the first platform admins. The app adds them when it starts and finds none
  in the database, and ignores the setting from then on (0024 D6), so changing it later does
  nothing. With none in either place nobody can create a food drive. The app logs a warning
  for either.
- Values can't hold spaces, quotes, backslashes or `$`; `boot.sh` stops with an error if one
  does.

**A shell on the instance:** `aws ssm start-session --target <instance id>` (needs the AWS
CLI's Session Manager plugin). Without the plugin, run single commands with
`aws ssm send-command --document-name AWS-RunShellScript`.

**A backup by hand:** `sudo /opt/fooddrivehq/backup.sh` on the instance.

**Restoring a backup** (replaces the demo database's contents), on the instance:

```bash
cd /opt/fooddrivehq
aws s3 ls s3://fooddrivehq-demo-258442726655/backups/              # pick one
aws s3 cp s3://fooddrivehq-demo-258442726655/backups/<file>.dump /tmp/restore.dump
sudo docker compose stop app
sudo docker compose exec -T postgres pg_restore -U fooddrivehq -d fooddrivehq \
  --clean --if-exists --single-transaction < /tmp/restore.dump
sudo docker compose up -d --wait && rm /tmp/restore.dump
```

The last step runs `database-users` and `migrate` before the app starts (0018), which gives the
tables of an older backup to the migration user and brings its schema up to date.
