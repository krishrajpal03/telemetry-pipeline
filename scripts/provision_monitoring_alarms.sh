#!/usr/bin/env bash

set -euo pipefail

export AWS_PROFILE="${AWS_PROFILE:-default}"
export AWS_REGION="${AWS_REGION:-ap-south-1}"
export AWS_PAGER=""

REPO_ROOT="$(
    cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd
)"

ALARM_GROUP="${1:-infrastructure}"

case "$ALARM_GROUP" in
    infrastructure)
        EXPECTED_COUNT=6
        ;;
    application)
        EXPECTED_COUNT=2
        ;;
    *)
        echo "Usage: $0 [infrastructure|application]" >&2
        exit 1
        ;;
esac

CONFIG_FILE="$REPO_ROOT/infra/monitoring/${ALARM_GROUP}-alarms.json"

INSTANCE_NAME="telemetry-pipeline-prod"
TOPIC_NAME="telemetry-pipeline-prod-alerts"

echo "===== AWS CLI VERSION ====="

aws --version

echo "===== TARGET AWS ACCOUNT ====="

aws sts get-caller-identity --output table

ACCOUNT_ID="$(
    aws sts get-caller-identity \
        --query Account \
        --output text
)"

INSTANCE_ID="$(
    aws ec2 describe-instances \
        --filters \
            "Name=tag:Name,Values=$INSTANCE_NAME" \
            "Name=instance-state-name,Values=running" \
        --query 'Reservations[].Instances[].InstanceId' \
        --output text
)"

if [[ ! "$INSTANCE_ID" =~ ^i-[0-9a-f]+$ ]]; then
    echo "Expected exactly one running production instance."
    exit 1
fi

TOPIC_ARN="arn:aws:sns:${AWS_REGION}:${ACCOUNT_ID}:${TOPIC_NAME}"

echo "===== TARGET CONFIGURATION ====="

echo "Region:      $AWS_REGION"
echo "Instance:    $INSTANCE_ID"
echo "SNS topic:   $TOPIC_ARN"
echo "Config file: $CONFIG_FILE"

echo "===== VERIFY SNS SUBSCRIPTION ====="

CONFIRMED="$(
    aws sns get-topic-attributes \
        --topic-arn "$TOPIC_ARN" \
        --query Attributes.SubscriptionsConfirmed \
        --output text
)"

if [[ "$CONFIRMED" != "1" ]]; then
    echo "Expected exactly one confirmed SNS subscription."
    exit 1
fi

WORK_DIR="$(mktemp -d)"

trap 'rm -rf -- "$WORK_DIR"' EXIT

echo "===== RENDER ALARM CONFIGURATION ====="

python3 - \
    "$CONFIG_FILE" \
    "$WORK_DIR" \
    "$INSTANCE_ID" \
    "$TOPIC_ARN" \
    "$EXPECTED_COUNT" <<'PY'
import json
import sys
from pathlib import Path

config_file = Path(sys.argv[1])
work_dir = Path(sys.argv[2])
instance_id = sys.argv[3]
topic_arn = sys.argv[4]

alarms = json.loads(config_file.read_text())

expected_count = int(sys.argv[5])

if len(alarms) != expected_count:
    raise ValueError(
        f"Expected exactly {expected_count} alarms"
    )

names = set()

for alarm in alarms:
    name = alarm["AlarmName"]

    if not name.startswith("telemetry-pipeline-prod-"):
        raise ValueError(f"Unexpected alarm name: {name}")

    if name in names:
        raise ValueError(f"Duplicate alarm name: {name}")

    names.add(name)

    if any(
        dimension["Name"] == "InstanceId"
        for dimension in alarm["Dimensions"]
    ):
        raise ValueError(f"InstanceId already configured: {name}")

    if not (
        1 <= alarm["DatapointsToAlarm"]
        <= alarm["EvaluationPeriods"]
    ):
        raise ValueError(f"Invalid evaluation settings: {name}")

    alarm["Dimensions"].append({
        "Name": "InstanceId",
        "Value": instance_id,
    })

    alarm["ActionsEnabled"] = True
    alarm["AlarmActions"] = [topic_arn]
    alarm["OKActions"] = [topic_arn]
    alarm["InsufficientDataActions"] = []

    alarm["Tags"] = [
        {"Key": "Project", "Value": "telemetry-pipeline"},
        {"Key": "Environment", "Value": "production"},
        {"Key": "ManagedBy", "Value": "provisioning-script"},
    ]

    output = work_dir / f"{name}.json"

    output.write_text(
        json.dumps(alarm, indent=4) + "\n"
    )

    print(
        f"{name}: "
        f"{alarm['MetricName']} "
        f"{alarm['ComparisonOperator']} "
        f"{alarm['Threshold']}"
    )
PY

echo "===== EXISTING PRODUCTION ALARMS ====="

aws cloudwatch describe-alarms \
    --alarm-name-prefix "telemetry-pipeline-prod-" \
    --query 'MetricAlarms[].{
        Name:AlarmName,
        State:StateValue
    }' \
    --output table

echo
echo "This operation creates or updates $EXPECTED_COUNT $ALARM_GROUP alarms."
echo "CloudWatch alarm charges may apply."

read -r -p "Type APPLY to continue: " CONFIRMATION

[[ "$CONFIRMATION" == "APPLY" ]] || exit 1

echo "===== PROVISIONING ALARMS ====="

for CONFIG in "$WORK_DIR"/*.json; do

    echo "Applying: $(basename "$CONFIG")"

    aws cloudwatch put-metric-alarm \
        --cli-input-json "file://$CONFIG"

done

echo "===== ALARM INVENTORY ====="

aws cloudwatch describe-alarms \
    --alarm-name-prefix "telemetry-pipeline-prod-" \
    --query 'MetricAlarms[].{
        Name:AlarmName,
        State:StateValue,
        ActionsEnabled:ActionsEnabled,
        Metric:MetricName,
        MissingData:TreatMissingData
    }' \
    --output table

echo "$ALARM_GROUP alarm provisioning completed."