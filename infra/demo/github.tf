# What GitHub Actions may do with the demo (decision 0006 D5, PLAN.md step 2d item 4):
# start it, stop it, and update it after CI pushes a new image. Actions signs in through the
# OIDC provider in infra/account, so there are no stored AWS keys.

data "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"
}

locals {
  # Only jobs in the GitHub environment `demo` can take this role, and that environment
  # only accepts deployments from main (set on GitHub: Settings > Environments). Production
  # will get its own environment and role, with an approval step (see PLAN.md).
  # The repo uses GitHub's immutable subject format (owner and repo IDs, not only names), so
  # a deleted and recreated repo with the same name can't take this role.
  github_subject = "repo:dustinaleksiuk@204134/fooddrivehq@1495312337:environment:demo"
}

resource "aws_iam_role" "github" {
  name        = "fooddrivehq-github-demo"
  description = "GitHub Actions, environment demo: start, stop and update the demo instance"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Federated = data.aws_iam_openid_connect_provider.github.arn }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          "token.actions.githubusercontent.com:sub" = local.github_subject
        }
      }
    }]
  })
}

# The only command Actions may run on the instance: rerun the boot service, which copies
# the server files from S3, pulls the latest images and restarts what changed, waiting
# until the stack is healthy. Actions can't run anything else there.
resource "aws_ssm_document" "update" {
  name            = "FoodDriveHQ-UpdateDemo"
  document_type   = "Command"
  document_format = "JSON"
  content = jsonencode({
    schemaVersion = "2.2"
    description   = "Food Drive HQ demo: fetch server files, pull the latest images, restart the stack"
    mainSteps = [{
      action = "aws:runShellScript"
      name   = "update"
      inputs = {
        timeoutSeconds = "900"
        runCommand = [
          "systemctl restart fooddrivehq-boot.service",
          "journalctl -u fooddrivehq-boot.service --since '-15min' --no-pager | tail -20",
        ]
      }
    }]
  })
}

resource "aws_iam_role_policy" "github" {
  name = "start-stop-update-demo"
  role = aws_iam_role.github.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "StartAndStopTheDemo"
        Effect   = "Allow"
        Action   = ["ec2:StartInstances", "ec2:StopInstances"]
        Resource = aws_instance.demo.arn
      },
      {
        # Describe calls can't be limited to one instance.
        Sid      = "SeeInstanceState"
        Effect   = "Allow"
        Action   = "ec2:DescribeInstances"
        Resource = "*"
      },
      {
        Sid      = "RunOnlyTheUpdateCommandOnTheDemo"
        Effect   = "Allow"
        Action   = "ssm:SendCommand"
        Resource = [aws_instance.demo.arn, aws_ssm_document.update.arn]
      },
      {
        # Reading a command's result can't be limited by resource either.
        Sid      = "ReadCommandResults"
        Effect   = "Allow"
        Action   = "ssm:GetCommandInvocation"
        Resource = "*"
      },
    ]
  })
}

output "github_role_arn" {
  value = aws_iam_role.github.arn
}
