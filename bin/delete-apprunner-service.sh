#!/usr/bin/env bash
set -euo pipefail

SERVICE_NAME="consultation-app-service"
DEFAULT_REGION="us-east-1"
AWS_PROFILE="aiengineer"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

if [[ -f "$PROJECT_ROOT/.env" ]]; then
  set -a
  source "$PROJECT_ROOT/.env"
  set +a
fi

AWS_REGION="${DEFAULT_AWS_REGION:-$DEFAULT_REGION}"

echo "============================================"
echo "  Delete AWS App Runner Service"
echo "============================================"
echo ""
echo "Service name : $SERVICE_NAME"
echo "Region       : $AWS_REGION"
echo "Profile      : $AWS_PROFILE"
echo ""

if ! command -v aws &>/dev/null; then
  echo "ERROR: AWS CLI is not installed."
  exit 1
fi

# Find the service ARN by name
echo "Looking up service '$SERVICE_NAME'..."

SERVICE_ARN=$(aws apprunner list-services \
  --profile "$AWS_PROFILE" \
  --region "$AWS_REGION" \
  --query "ServiceSummaryList[?ServiceName=='${SERVICE_NAME}'].ServiceArn | [0]" \
  --output text 2>/dev/null || true)

if [[ -z "$SERVICE_ARN" || "$SERVICE_ARN" == "None" ]]; then
  echo "Service '$SERVICE_NAME' not found. Nothing to delete."
  exit 0
fi

echo "Found service: $SERVICE_ARN"
echo ""

read -p "Are you sure you want to delete '$SERVICE_NAME'? (y/N) " -n 1 -r
echo ""

if [[ ! $REPLY =~ ^[Yy]$ ]]; then
  echo "Cancelled."
  exit 0
fi

echo ""
echo "Deleting service..."

aws apprunner delete-service \
  --service-arn "$SERVICE_ARN" \
  --profile "$AWS_PROFILE" \
  --region "$AWS_REGION"

echo ""
echo "============================================"
echo "  Deletion initiated!"
echo "============================================"
echo ""
echo "The service is being deleted asynchronously."
echo "Monitor progress with:"
echo "  aws apprunner describe-service --service-arn \"$SERVICE_ARN\" --profile $AWS_PROFILE --region $AWS_REGION --query \"Service.Status\""
echo ""
echo "Note: The service name '$SERVICE_NAME' cannot be reused for 90 days."
echo ""

# Optionally clean up the auto-scaling config
AUTOSCALE_NAME="consult-app-autoscale"

AUTOSCALE_ARN=$(aws apprunner list-auto-scaling-configurations \
  --profile "$AWS_PROFILE" \
  --region "$AWS_REGION" \
  --query "AutoScalingConfigurationSummaryList[?AutoScalingConfigurationName=='${AUTOSCALE_NAME}'] | [0].AutoScalingConfigurationArn" \
  --output text 2>/dev/null || true)

if [[ -n "$AUTOSCALE_ARN" && "$AUTOSCALE_ARN" != "None" ]]; then
  echo "Cleaning up auto-scaling configuration..."
  aws apprunner delete-auto-scaling-configuration \
    --auto-scaling-configuration-arn "$AUTOSCALE_ARN" \
    --profile "$AWS_PROFILE" \
    --region "$AWS_REGION" >/dev/null 2>&1 || true
  echo "  Deleted: $AUTOSCALE_NAME"
  echo ""
fi
