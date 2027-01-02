#!/usr/bin/env bash

set -euo pipefail

export AWS_PROFILE="${AWS_PROFILE:-default}"
export AWS_REGION="${AWS_REGION:-ap-south-1}"
export AWS_PAGER=""

TOPIC_NAME="telemetry-pipeline-prod-alerts"

echo "===== TARGET AWS ACCOUNT ====="

aws sts get-caller-identity --output table

echo "Region: $AWS_REGION"
echo "SNS topic: $TOPIC_NAME"

read -r -p "Enter notification email address: " EMAIL

if [[ ! "$EMAIL" =~ ^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$ ]]; then
    echo "Invalid email address"
    exit 1
fi

read -r -p "Type CREATE to provision SNS notifications: " CONFIRMATION

[[ "$CONFIRMATION" == "CREATE" ]] || exit 1

echo "===== CREATING SNS TOPIC ====="

TOPIC_ARN="$(
    aws sns create-topic \
        --name "$TOPIC_NAME" \
        --tags \
            Key=Project,Value=telemetry-pipeline \
            Key=Environment,Value=production \
            Key=ManagedBy,Value=provisioning-script \
        --query TopicArn \
        --output text
)"

echo "Topic: $TOPIC_ARN"

echo "===== CHECKING EXISTING SUBSCRIPTION ====="

EXISTING="$(
    aws sns list-subscriptions-by-topic \
        --topic-arn "$TOPIC_ARN" \
        --output json |
    python3 -c '
import json
import sys

email = sys.argv[1]
data = json.load(sys.stdin)

matches = [
    s for s in data["Subscriptions"]
    if s["Protocol"] == "email"
    and s["Endpoint"] == email
]

print(len(matches))
' "$EMAIL"
)"

if [[ "$EXISTING" == "0" ]]; then

    echo "===== CREATING EMAIL SUBSCRIPTION ====="

    aws sns subscribe \
        --topic-arn "$TOPIC_ARN" \
        --protocol email \
        --notification-endpoint "$EMAIL" \
        --output json

else

    echo "Email subscription already exists"

fi

echo "===== SUBSCRIPTION STATUS ====="

aws sns list-subscriptions-by-topic \
    --topic-arn "$TOPIC_ARN" \
    --query 'Subscriptions[].{
        Protocol:Protocol,
        Status:SubscriptionArn
    }' \
    --output table

echo "Check your inbox for the SNS confirmation email."