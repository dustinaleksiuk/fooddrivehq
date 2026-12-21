# The phase 1 demo server (decision 0006 D2): one stoppable t4g.small running the Compose
# stack in deploy/ (app, Postgres 16, Caddy) at demo.citywidefooddrive.org.
#
# - No SSH and no key pair: sign in with Session Manager (see outputs).
# - No fixed IP: at every boot the instance points the demo record at its own address.
# - It stops itself (stop, not terminate) 4 hours after boot.
# - Demo data only, but kept (decision 0009): Postgres data and Caddy's certificates live on
#   a separate volume that outlives the instance, the server files come from S3 at every
#   boot, and every shutdown backs the database up to S3.

terraform {
  required_version = ">= 1.17"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.7"
    }
  }

  backend "s3" {
    bucket       = "fooddrivehq-tfstate-258442726655"
    key          = "demo/terraform.tfstate"
    region       = "ca-central-1"
    encrypt      = true
    use_lockfile = true
  }
}

locals {
  region       = "ca-central-1"
  domain       = "citywidefooddrive.org"
  site_address = "demo.${local.domain}"
  name         = "fooddrivehq-demo"
  stop_after   = "4h" # systemd time span, counted from boot

  # The data volume can only attach to an instance in its own zone, so both live here.
  availability_zone = "ca-central-1a"
  data_dir          = "/srv/fooddrivehq-data"
  backup_days       = 35
}

provider "aws" {
  region = local.region

  # Refuse to run against any other account (e.g. the Signal Eleven management account).
  allowed_account_ids = ["258442726655"]

  default_tags {
    tags = {
      Project   = "FoodDriveHQ"
      ManagedBy = "Terraform"
      Stack     = "demo"
    }
  }
}

data "aws_caller_identity" "current" {}

# The zone itself is managed in infra/account; look it up by name.
data "aws_route53_zone" "main" {
  name = local.domain
}

# Canonical's current Ubuntu 24.04 arm64 image. New images come out often; ignore_changes
# on the instance keeps a new one from replacing the server. Security updates install
# themselves (unattended-upgrades is on by default).
data "aws_ssm_parameter" "ubuntu" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/arm64/hvm/ebs-gp3/ami-id"
}

# --- Network -----------------------------------------------------------------------------
# The account's default VPC and its default subnet in our zone (public IPv4 on launch).

data "aws_vpc" "default" {
  default = true
}

data "aws_subnet" "demo" {
  vpc_id            = data.aws_vpc.default.id
  availability_zone = local.availability_zone
  default_for_az    = true
}

resource "aws_security_group" "demo" {
  name        = local.name
  description = "Food Drive HQ demo: HTTP and HTTPS in, anything out. No SSH."
  vpc_id      = data.aws_vpc.default.id
}

resource "aws_vpc_security_group_ingress_rule" "http" {
  security_group_id = aws_security_group.demo.id
  description       = "HTTP (redirect to HTTPS, Lets Encrypt challenges)"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
}

resource "aws_vpc_security_group_ingress_rule" "https" {
  security_group_id = aws_security_group.demo.id
  description       = "HTTPS"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_vpc_security_group_ingress_rule" "http3" {
  security_group_id = aws_security_group.demo.id
  description       = "HTTP/3 (QUIC)"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "udp"
  from_port         = 443
  to_port           = 443
}

resource "aws_vpc_security_group_egress_rule" "all" {
  security_group_id = aws_security_group.demo.id
  description       = "Packages, images, AWS APIs, Lets Encrypt"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

# --- Settings ----------------------------------------------------------------------------
# The Postgres passwords are generated here and kept in Parameter Store (encrypted with the
# account's default SSM key). They are also in the Terraform state, which is encrypted and
# private (infra/bootstrap). Letters and digits only, so they need no quoting anywhere.

# Made by hand, never by Terraform (infra/README.md), so their values stay out of the state
# and out of this public repo; boot.sh leaves a missing one out of the app's settings:
#   mailjet-api-key, mailjet-secret-key   SecureString, Mailjet's SMTP user name and password
#   platform-admins                       String, emails separated by commas
locals {
  parameter_prefix = "/fooddrivehq/demo"
}

resource "random_password" "postgres" {
  length  = 32
  special = false
}

resource "aws_ssm_parameter" "postgres_password" {
  name  = "${local.parameter_prefix}/postgres-password"
  type  = "SecureString"
  value = random_password.postgres.result
}

# The migration user's and the app's own (decision 0018 D2). database-users.sql sets them at
# every deploy, so replacing one here takes effect at the next restart.
resource "random_password" "database_user" {
  for_each = toset(["migrator", "app"])
  length   = 32
  special  = false
}

resource "aws_ssm_parameter" "database_user_password" {
  for_each = random_password.database_user
  name     = "${local.parameter_prefix}/${each.key}-password"
  type     = "SecureString"
  value    = each.value.result
}

# --- Data disk (decision 0009 D1) --------------------------------------------------------
# Holds Postgres data and Caddy's certificates. Outlives any instance; the boot script
# formats it the first time and mounts it at local.data_dir.

resource "aws_ebs_volume" "data" {
  availability_zone = local.availability_zone
  type              = "gp3"
  size              = 10
  encrypted         = true

  tags = {
    Name = "${local.name}-data"
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_volume_attachment" "data" {
  device_name = "/dev/sdf"
  volume_id   = aws_ebs_volume.data.id
  instance_id = aws_instance.demo.id

  # Detaching (when the instance is replaced) first stops the instance, so Postgres shuts
  # down cleanly and the shutdown backup runs.
  stop_instance_before_detaching = true
}

# --- Bucket: server files and backups (decision 0009 D2, D3) ------------------------------
# config/   the Compose file, Caddyfile and scripts; the instance copies them at every boot.
# backups/  a pg_dump from every shutdown, kept local.backup_days days.

resource "aws_s3_bucket" "demo" {
  bucket = "fooddrivehq-demo-${data.aws_caller_identity.current.account_id}"

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_public_access_block" "demo" {
  bucket                  = aws_s3_bucket.demo.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "demo" {
  bucket = aws_s3_bucket.demo.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# Versioning: an overwritten or deleted backup can still be recovered until it expires.
resource "aws_s3_bucket_versioning" "demo" {
  bucket = aws_s3_bucket.demo.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "demo" {
  bucket = aws_s3_bucket.demo.id

  rule {
    id     = "expire-backups"
    status = "Enabled"
    filter {
      prefix = "backups/"
    }
    expiration {
      days = local.backup_days
    }
    noncurrent_version_expiration {
      noncurrent_days = local.backup_days
    }
  }

  rule {
    id     = "expire-old-config"
    status = "Enabled"
    filter {
      prefix = "config/"
    }
    noncurrent_version_expiration {
      noncurrent_days = 90
    }
  }

  rule {
    id     = "abort-incomplete-uploads"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }

  depends_on = [aws_s3_bucket_versioning.demo]
}

resource "aws_s3_bucket_policy" "demo" {
  bucket = aws_s3_bucket.demo.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "HttpsOnly"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource  = [aws_s3_bucket.demo.arn, "${aws_s3_bucket.demo.arn}/*"]
      Condition = { Bool = { "aws:SecureTransport" = "false" } }
    }]
  })
  depends_on = [aws_s3_bucket_public_access_block.demo]
}

locals {
  template_values = {
    region                      = local.region
    zone_id                     = data.aws_route53_zone.main.zone_id
    site_address                = local.site_address
    postgres_password_parameter = aws_ssm_parameter.postgres_password.name
    migrator_password_parameter = aws_ssm_parameter.database_user_password["migrator"].name
    app_password_parameter      = aws_ssm_parameter.database_user_password["app"].name
    parameter_prefix            = local.parameter_prefix
    smtp_host                   = "in-v3.mailjet.com"
    data_dir                    = local.data_dir
    bucket                      = aws_s3_bucket.demo.id
    # NVMe serial of an EBS volume: its ID without the dash (vol-0abc -> vol0abc).
    volume_serial = replace(aws_ebs_volume.data.id, "-", "")
  }

  # Changing any of these means: terraform apply (uploads them), then restart the instance.
  server_files = {
    "compose.yaml"       = file("${path.module}/../../deploy/compose.yaml")
    "database-users.sql" = file("${path.module}/../../deploy/database-users.sql")
    "Caddyfile"          = file("${path.module}/../../deploy/Caddyfile")
    "boot.sh"            = templatefile("${path.module}/boot.sh.tftpl", local.template_values)
    "backup.sh"          = templatefile("${path.module}/backup.sh.tftpl", local.template_values)
  }
}

resource "aws_s3_object" "server_files" {
  for_each = local.server_files
  bucket   = aws_s3_bucket.demo.id
  key      = "config/${each.key}"
  content  = each.value
}

# --- What the instance may do ------------------------------------------------------------

resource "aws_iam_role" "instance" {
  name = local.name
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

# Session Manager sign-in (instead of SSH).
resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.instance.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy" "instance" {
  name = "update-demo-record-and-read-settings"
  role = aws_iam_role.instance.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "UpsertOnlyTheDemoARecord"
        Effect   = "Allow"
        Action   = "route53:ChangeResourceRecordSets"
        Resource = data.aws_route53_zone.main.arn
        Condition = {
          "ForAllValues:StringEquals" = {
            "route53:ChangeResourceRecordSetsNormalizedRecordNames" = [local.site_address]
            "route53:ChangeResourceRecordSetsRecordTypes"           = ["A"]
            "route53:ChangeResourceRecordSetsActions"               = ["UPSERT"]
          }
        }
      },
      {
        Sid      = "ReadDemoSettings"
        Effect   = "Allow"
        Action   = ["ssm:GetParameter", "ssm:GetParameters"]
        Resource = "arn:aws:ssm:${local.region}:${data.aws_caller_identity.current.account_id}:parameter${local.parameter_prefix}/*"
      },
      {
        Sid       = "ListServerFilesAndBackups"
        Effect    = "Allow"
        Action    = "s3:ListBucket"
        Resource  = aws_s3_bucket.demo.arn
        Condition = { StringLike = { "s3:prefix" = ["config/*", "backups/*"] } }
      },
      {
        Sid      = "ReadServerFilesAndBackups"
        Effect   = "Allow"
        Action   = "s3:GetObject"
        Resource = ["${aws_s3_bucket.demo.arn}/config/*", "${aws_s3_bucket.demo.arn}/backups/*"]
      },
      {
        # Write new backups; no permission to delete any (and versioning keeps overwritten ones).
        Sid      = "WriteBackups"
        Effect   = "Allow"
        Action   = "s3:PutObject"
        Resource = "${aws_s3_bucket.demo.arn}/backups/*"
      },
    ]
  })
}

resource "aws_iam_instance_profile" "instance" {
  name = local.name
  role = aws_iam_role.instance.name
}

# --- The instance ------------------------------------------------------------------------
# First boot (cloud-init): install Docker and the AWS CLI, write the systemd units. Every
# boot: fooddrivehq-boot.service copies the server files from S3 and runs boot.sh;
# fooddrivehq-backup.service runs backup.sh at shutdown; a timer stops the instance after
# local.stop_after. Changing anything in this block replaces the instance; that is safe,
# because the data volume (with the database and certificates) moves to the new one.

locals {
  cloud_config = {
    package_update = true
    packages       = ["docker.io", "docker-compose-v2", "unzip"]
    write_files = [
      {
        # Docker waits for the data disk, so containers restarted at boot never see an
        # empty folder on the root disk. (fstab gets the entry on the first boot.)
        path    = "/etc/systemd/system/docker.service.d/data-disk.conf"
        content = <<-UNIT
          [Unit]
          RequiresMountsFor=${local.data_dir}
        UNIT
      },
      {
        path    = "/etc/systemd/system/fooddrivehq-boot.service"
        content = <<-UNIT
          [Unit]
          Description=Food Drive HQ: mount data, update DNS, write settings, start the stack
          Wants=network-online.target
          After=network-online.target docker.service
          Requires=docker.service

          [Service]
          Type=oneshot
          RemainAfterExit=yes
          Environment=AWS_DEFAULT_REGION=${local.region}
          ExecStartPre=/usr/bin/mkdir -p /opt/fooddrivehq
          ExecStartPre=/usr/local/bin/aws s3 cp --recursive --only-show-errors s3://${aws_s3_bucket.demo.id}/config/ /opt/fooddrivehq/
          ExecStartPre=/usr/bin/chmod 0755 /opt/fooddrivehq/boot.sh /opt/fooddrivehq/backup.sh
          ExecStart=/opt/fooddrivehq/boot.sh
          TimeoutStartSec=15min

          [Install]
          WantedBy=multi-user.target
        UNIT
      },
      {
        # Started after the stack; at shutdown it stops (runs the backup) before Docker and
        # the network go down.
        path    = "/etc/systemd/system/fooddrivehq-backup.service"
        content = <<-UNIT
          [Unit]
          Description=Food Drive HQ: back up the database at shutdown
          Wants=network-online.target
          After=network-online.target docker.service fooddrivehq-boot.service
          RequiresMountsFor=${local.data_dir}

          [Service]
          Type=oneshot
          RemainAfterExit=yes
          ExecStart=/usr/bin/true
          ExecStop=/opt/fooddrivehq/backup.sh
          TimeoutStopSec=10min

          [Install]
          WantedBy=multi-user.target
        UNIT
      },
      {
        path    = "/etc/systemd/system/fooddrivehq-autostop.service"
        content = <<-UNIT
          [Unit]
          Description=Food Drive HQ: stop the demo instance

          [Service]
          Type=oneshot
          ExecStart=/usr/bin/systemctl poweroff
        UNIT
      },
      {
        path    = "/etc/systemd/system/fooddrivehq-autostop.timer"
        content = <<-UNIT
          [Unit]
          Description=Food Drive HQ: stop the demo instance ${local.stop_after} after boot

          [Timer]
          OnBootSec=${local.stop_after}

          [Install]
          WantedBy=timers.target
        UNIT
      },
    ]
    runcmd = [
      # AWS CLI v2 from AWS's installer (not the snap: the backup runs at shutdown, when
      # snap mounts may already be gone).
      "cd /tmp && curl -sSfo awscliv2.zip https://awscli.amazonaws.com/awscli-exe-linux-aarch64.zip && unzip -q awscliv2.zip && ./aws/install && rm -rf aws awscliv2.zip",
      ["systemctl", "daemon-reload"],
      ["systemctl", "enable", "--now", "fooddrivehq-autostop.timer"],
      ["systemctl", "enable", "--now", "fooddrivehq-boot.service"],
      ["systemctl", "enable", "--now", "fooddrivehq-backup.service"],
    ]
  }
}

resource "aws_instance" "demo" {
  ami                    = data.aws_ssm_parameter.ubuntu.value
  instance_type          = "t4g.small"
  iam_instance_profile   = aws_iam_instance_profile.instance.name
  subnet_id              = data.aws_subnet.demo.id
  vpc_security_group_ids = [aws_security_group.demo.id]

  # Shutting down from inside (the auto-stop timer) stops the instance; it is not deleted.
  instance_initiated_shutdown_behavior = "stop"

  user_data = "#cloud-config\n${yamlencode(local.cloud_config)}"
  # cloud-init only runs user data on the first boot, so a change to it replaces the
  # instance. The data volume moves to the new one.
  user_data_replace_on_change = true

  # Before the first boot: the server files in S3, the permissions to read them, and the
  # firewall rules (without the outbound rule the first boot can't install anything).
  depends_on = [
    aws_s3_object.server_files,
    aws_iam_role_policy.instance,
    aws_vpc_security_group_egress_rule.all,
    aws_vpc_security_group_ingress_rule.http,
    aws_vpc_security_group_ingress_rule.https,
  ]

  metadata_options {
    http_tokens                 = "required" # IMDSv2 only
    http_put_response_hop_limit = 1          # containers can't reach the instance's credentials
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = 20
    encrypted   = true
  }

  tags = {
    Name = local.name
  }

  lifecycle {
    ignore_changes = [ami]
  }
}

output "instance_id" {
  value = aws_instance.demo.id
}

output "backups" {
  value = "s3://${aws_s3_bucket.demo.id}/backups/"
}

output "url" {
  value = "https://${local.site_address}/health"
}

output "session_manager" {
  description = "Open a shell on the instance (needs the Session Manager plugin for the AWS CLI)."
  value       = "aws ssm start-session --target ${aws_instance.demo.id}"
}
