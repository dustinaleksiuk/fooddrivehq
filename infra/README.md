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
