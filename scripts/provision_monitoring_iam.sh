#!/usr/bin/env bash

set -euo pipefail

export AWS_PROFILE="${AWS_PROFILE:-default}"
export AWS_REGION="${AWS_REGION:-ap-south-1}"
export AWS_PAGER=""

REPO_ROOT="$(
    cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd
)"

IAM_DIR="$REPO_ROOT/infra/monitoring/iam"

ROLE_NAME="telemetry-pipeline-prod-monitoring-role"
POLICY_NAME="telemetry-pipeline-prod-monitoring-policy"
PROFILE_NAME="telemetry-pipeline-prod-monitoring-profile"

ACCOUNT_ID="$(
    aws sts get-caller-identity \
        --query Account \
        --output text
)"

POLICY_ARN="arn:aws:iam::${ACCOUNT_ID}:policy/${POLICY_NAME}"

echo "===== VALIDATING POLICY FILES ====="

python3 -m json.tool "$IAM_DIR/trust-policy.json" >/dev/null
python3 -m json.tool "$IAM_DIR/metrics-policy.json" >/dev/null

echo "===== TARGET AWS ACCOUNT ====="

aws sts get-caller-identity --output table

echo "Region: $AWS_REGION"
echo "Role: $ROLE_NAME"
echo "Policy: $POLICY_NAME"
echo "Instance profile: $PROFILE_NAME"

read -r -p "Type CREATE to provision IAM resources: " CONFIRMATION

if [[ "$CONFIRMATION" != "CREATE" ]]; then
    echo "Provisioning cancelled"
    exit 1
fi

echo "===== CREATING IAM ROLE ====="

aws iam create-role \
    --role-name "$ROLE_NAME" \
    --assume-role-policy-document \
        "file://$IAM_DIR/trust-policy.json" \
    --description "Least-privilege monitoring role for telemetry production EC2" \
    --tags \
        Key=Project,Value=telemetry-pipeline \
        Key=Environment,Value=production \
        Key=ManagedBy,Value=provisioning-script \
    --query 'Role.{Name:RoleName,Arn:Arn}' \
    --output table

echo "===== CREATING IAM POLICY ====="

aws iam create-policy \
    --policy-name "$POLICY_NAME" \
    --policy-document \
        "file://$IAM_DIR/metrics-policy.json" \
    --description "Restrict production monitoring metric publishing" \
    --tags \
        Key=Project,Value=telemetry-pipeline \
        Key=Environment,Value=production \
        Key=ManagedBy,Value=provisioning-script \
    --query 'Policy.{Name:PolicyName,Arn:Arn}' \
    --output table

echo "===== ATTACHING POLICY TO ROLE ====="

aws iam attach-role-policy \
    --role-name "$ROLE_NAME" \
    --policy-arn "$POLICY_ARN"

echo "===== CREATING INSTANCE PROFILE ====="

aws iam create-instance-profile \
    --instance-profile-name "$PROFILE_NAME" \
    --tags \
        Key=Project,Value=telemetry-pipeline \
        Key=Environment,Value=production \
        Key=ManagedBy,Value=provisioning-script \
    --query 'InstanceProfile.{
        Name:InstanceProfileName,
        Arn:Arn
    }' \
    --output table

echo "===== ADDING ROLE TO INSTANCE PROFILE ====="

aws iam add-role-to-instance-profile \
    --instance-profile-name "$PROFILE_NAME" \
    --role-name "$ROLE_NAME"

echo "===== IAM RESOURCE VERIFICATION ====="

aws iam list-attached-role-policies \
    --role-name "$ROLE_NAME" \
    --output table

aws iam get-instance-profile \
    --instance-profile-name "$PROFILE_NAME" \
    --query 'InstanceProfile.{
        Name:InstanceProfileName,
        Roles:Roles[].RoleName
    }' \
    --output json

echo "===== IAM PROVISIONING COMPLETE ====="
echo "Instance profile has NOT been attached to EC2."