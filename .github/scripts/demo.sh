#!/usr/bin/env bash
# Start, stop or update the demo instance (PLAN.md step 2d item 4). Used by the workflows in
# .github/workflows; needs AWS credentials for the fooddrivehq-github-demo role (infra/demo).
#
#   demo.sh start    start it and wait until the site is healthy
#   demo.sh stop     stop it (the instance backs the database up as it shuts down)
#   demo.sh update   if it is running, pull the latest images and restart; else do nothing
set -euo pipefail

NAME=fooddrivehq-demo
SITE=demo.citywidefooddrive.org
DOCUMENT=FoodDriveHQ-UpdateDemo

# The instance is found by its Name tag, so a replaced instance needs no workflow change.
instance_id() {
  local ids
  ids=$(aws ec2 describe-instances \
    --filters "Name=tag:Name,Values=$NAME" \
              "Name=instance-state-name,Values=pending,running,stopping,stopped" \
    --query 'Reservations[].Instances[].InstanceId' --output text)
  [ "$(wc -w <<<"$ids")" -eq 1 ] || { echo "Expected one $NAME instance, found: '$ids'" >&2; exit 1; }
  echo "$ids"
}

state() {
  aws ec2 describe-instances --instance-ids "$1" \
    --query 'Reservations[0].Instances[0].State.Name' --output text
}

# Asks the instance's current IP directly, so a resolver still holding an old DNS answer
# can't fail the check (the boot script updates the record; TTL 60 s).
wait_healthy() {
  local ip body
  ip=$(aws ec2 describe-instances --instance-ids "$1" \
    --query 'Reservations[0].Instances[0].PublicIpAddress' --output text)
  echo "Waiting for https://$SITE/health on $ip"
  for _ in $(seq 60); do
    body=$(curl -s -m 5 --resolve "$SITE:443:$ip" "https://$SITE/health" || true)
    if [ "$body" = Healthy ]; then echo "Healthy: https://$SITE"; return 0; fi
    sleep 10
  done
  echo "Not healthy after 10 minutes (last answer: '$body')" >&2
  return 1
}

id=$(instance_id)
echo "Instance $id is $(state "$id")"

case "${1:-}" in
  start)
    aws ec2 start-instances --instance-ids "$id" >/dev/null
    aws ec2 wait instance-running --instance-ids "$id"
    wait_healthy "$id"
    echo "It stops itself 4 hours after boot."
    ;;
  stop)
    aws ec2 stop-instances --instance-ids "$id" >/dev/null
    aws ec2 wait instance-stopped --instance-ids "$id"
    echo "Stopped."
    ;;
  update)
    if [ "$(state "$id")" != running ]; then
      echo "Not running: nothing to update. It pulls the latest image when it next starts."
      exit 0
    fi
    command_id=$(aws ssm send-command --instance-ids "$id" --document-name "$DOCUMENT" \
      --query Command.CommandId --output text)
    echo "Running $DOCUMENT ($command_id)"
    for _ in $(seq 100); do
      sleep 10
      status=$(aws ssm get-command-invocation --command-id "$command_id" --instance-id "$id" \
        --query Status --output text 2>/dev/null || echo Pending)
      case "$status" in Pending|InProgress|Delayed) continue ;; *) break ;; esac
    done
    aws ssm get-command-invocation --command-id "$command_id" --instance-id "$id" \
      --query '[StandardOutputContent,StandardErrorContent]' --output text
    [ "$status" = Success ] || { echo "Update finished with status $status" >&2; exit 1; }
    wait_healthy "$id"
    ;;
  *)
    echo "Usage: $0 start|stop|update" >&2
    exit 2
    ;;
esac
