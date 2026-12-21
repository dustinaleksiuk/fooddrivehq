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

# Mailjet sends the sign-in emails (decision 0017 D10). Values as Mailjet's
# "Senders & Domains" page gives them. None is secret: they are public DNS records.

# Proves to Mailjet that we own the domain.
resource "aws_route53_record" "mailjet_ownership" {
  zone_id = aws_route53_zone.main.zone_id
  name    = "mailjet._0ce8e9f4.citywidefooddrive.org"
  type    = "TXT"
  ttl     = 300
  records = ["0ce8e9f49805aab6ef20a65e4e17d0fa"]
}

# SPF: mail servers allowed to send as this domain (Mailjet and Google Workspace).
# A domain may have only one SPF string.
resource "aws_route53_record" "spf" {
  zone_id = aws_route53_zone.main.zone_id
  name    = "citywidefooddrive.org"
  type    = "TXT"
  ttl     = 300
  records = ["v=spf1 include:_spf.google.com include:spf.mailjet.com ~all"]
}

# DKIM: Mailjet's public key for signing our mail.
locals {
  mailjet_dkim = "k=rsa; p=MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEA0FxaimXHzYA6BgtdSsCybAbry82gIKsprn7zQ24wSv7xWPWojMzysydk31b2WQjAExeGApsQA0tZXe5BT6mIUOXX1eN3ENrlObVkIkmILCAXBky2JFFXafxGeTF3Ra7gPQv4kL0aQu03DX/6VcZ9BxvyjD40CBmNSvNBMdVtSp9yexSvul3ck/lT/9L5wvIBXIXD7/QR9Elum1XwSAmfRrxrsbr9YB1scVdFkoIS6NzLWwBZTxOQrUkAqQGafSrWN+KM+SbqFEf2kDDSYrc0W2L9yGHP7F9ChtQn12gRcoYbRUcl8KPAAHjK++UM1kXzTPBOrI0gqpNn16oMEokgQQIDAQAB"
}

resource "aws_route53_record" "mailjet_dkim" {
  zone_id = aws_route53_zone.main.zone_id
  name    = "mailjet._domainkey.citywidefooddrive.org"
  type    = "TXT"
  ttl     = 300
  # One TXT string holds at most 255 characters, so the key goes in as several strings,
  # which receivers join back together.
  records = [join("\"\"", regexall(".{1,255}", local.mailjet_dkim))]
}

# Google Workspace receives the domain's mail: it is a user alias domain of Dustin's
# Workspace, and the admin address is a Google Group there. Values as Google's admin
# console gives them; public DNS records, nothing secret.

# Proves to Google that we own the domain.
resource "aws_route53_record" "google_verification" {
  zone_id = aws_route53_zone.main.zone_id
  name    = "zpll644xfp2e.citywidefooddrive.org"
  type    = "CNAME"
  ttl     = 300
  records = ["gv-rkxset2i6plze5.dv.googlehosted.com"]
}

resource "aws_route53_record" "mx" {
  zone_id = aws_route53_zone.main.zone_id
  name    = "citywidefooddrive.org"
  type    = "MX"
  ttl     = 300
  records = ["1 smtp.google.com"]
}

# DKIM: Google's public key for signing mail sent from the domain through Gmail.
locals {
  google_dkim = "v=DKIM1; k=rsa; p=MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAm/LuOIppMKvBpLF0cCdAywYQYBKqEvIIy9EKkp8MTfqXYMOFah4La57qVOtYN2CU1vTU5dbwDqPDjaOo8Ry2Vf+5B7lPJbsblhRfxStIbl5po2x/hEn49kQiNgA5s1sq7bkYdAswD182PXJo+V9D/GfvJv30KShVPW4xROSfjqC8P4/vtnVEbjY35/PQpqurVSM3fKSWf6KYFZLCpQAhWfNkF4ja3i8ZwQeqrolh13v1AeBRl7ttrBODKTswjr/PJarxisQMuUPlFXCCcDI0MEnZkw8JePmVuBkCQfrQL8RI3IsRjjnNy40kw9pqV+IymkguvIud2FuWE1eJNNXvYwIDAQAB"
}

resource "aws_route53_record" "google_dkim" {
  zone_id = aws_route53_zone.main.zone_id
  name    = "google._domainkey.citywidefooddrive.org"
  type    = "TXT"
  ttl     = 300
  # Split into 255-character strings, as for Mailjet's key above.
  records = [join("\"\"", regexall(".{1,255}", local.google_dkim))]
}

# DMARC: report only for now (p=none); tighten once reports show Mailjet and Google pass.
resource "aws_route53_record" "dmarc" {
  zone_id = aws_route53_zone.main.zone_id
  name    = "_dmarc.citywidefooddrive.org"
  type    = "TXT"
  ttl     = 300
  records = ["v=DMARC1; p=none; rua=mailto:fooddrive-admin@citywidefooddrive.org"]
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
