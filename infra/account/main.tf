# Account-wide pieces that outlive any one server: the DNS zone, the budget alert, and the
# OIDC provider that lets GitHub Actions sign in to AWS without stored keys.

terraform {
  required_version = ">= 1.17"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  backend "s3" {
    bucket       = "fooddrivehq-tfstate-258442726655"
    key          = "account/terraform.tfstate"
    region       = "ca-central-1"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = "ca-central-1"

  # Refuse to run against any other account (e.g. the Signal Eleven management account).
  allowed_account_ids = ["258442726655"]

  default_tags {
    tags = {
      Project   = "FoodDriveHQ"
      ManagedBy = "Terraform"
      Stack     = "account"
    }
  }
}

variable "budget_email" {
  description = "Where budget alerts go. Set in the git-ignored terraform.tfvars; the repo is public."
  type        = string
}

variable "monthly_budget_usd" {
  description = "Monthly spending that triggers an alert, in US dollars."
  type        = number
  default     = 20
}

# --- DNS ---------------------------------------------------------------------------------
# The domain is registered at HostPapa; its name servers must point at this zone's.
# The demo server writes its own `demo.` record at boot (no Elastic IP), so that record is
# not managed here.

resource "aws_route53_zone" "main" {
  name    = "citywidefooddrive.org"
  comment = "Food Drive HQ"

  lifecycle {
    prevent_destroy = true
  }
}

# --- Budget ------------------------------------------------------------------------------
# Emails when actual spending, or AWS's forecast for the month, passes the limit.

resource "aws_budgets_budget" "monthly" {
  name         = "fooddrivehq-monthly"
  budget_type  = "COST"
  limit_amount = tostring(var.monthly_budget_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.budget_email]
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = [var.budget_email]
  }
}

# --- GitHub Actions sign-in --------------------------------------------------------------
# Only the identity provider lives here. The role Actions takes on, and what it may do, is
# defined next to the resources it acts on (infra/demo).

resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

output "zone_id" {
  value = aws_route53_zone.main.zone_id
}

output "name_servers" {
  description = "Set these four at HostPapa."
  value       = aws_route53_zone.main.name_servers
}

output "github_oidc_provider_arn" {
  value = aws_iam_openid_connect_provider.github.arn
}
