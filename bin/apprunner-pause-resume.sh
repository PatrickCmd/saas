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

usage() {
  echo "Usage: $0 <pause|resume|status>"
  echo ""
  echo "Commands:"
  echo "  pause   - Pause the service (stops compute, saves costs)"
  echo "  resume  - Resume a paused service"
  echo "  status  - Check the current service status"
  exit 1
}

if [[ $# -lt 1 ]]; then
  usage
fi

ACTION="$1"

if ! command -v aws &>/dev/null; then
  echo "ERROR: AWS CLI is not installed."
  exit 1
fi

# Look up service ARN
SERVICE_ARN=$(aws apprunner list-services \
  --profile "$AWS_PROFILE" \
  --region "$AWS_REGION" \
  --query "ServiceSummaryList[?ServiceName=='${SERVICE_NAME}'].ServiceArn | [0]" \
  --output text 2>/dev/null || true)

if [[ -z "$SERVICE_ARN" || "$SERVICE_ARN" == "None" ]]; then
  echo "ERROR: Service '$SERVICE_NAME' not found in $AWS_REGION."
  exit 1
fi

get_status() {
  aws apprunner describe-service \
    --service-arn "$SERVICE_ARN" \
    --profile "$AWS_PROFILE" \
    --region "$AWS_REGION" \
    --query "Service.{Status:Status,URL:ServiceUrl}" \
    --output table 2>/dev/null
}

case "$ACTION" in
  pause)
    echo "============================================"
    echo "  Pausing App Runner Service"
    echo "============================================"
    echo ""
    echo "Service : $SERVICE_NAME"
    echo "Region  : $AWS_REGION"
    echo ""

    CURRENT_STATUS=$(aws apprunner describe-service \
      --service-arn "$SERVICE_ARN" \
      --profile "$AWS_PROFILE" \
      --region "$AWS_REGION" \
      --query "Service.Status" --output text)

    if [[ "$CURRENT_STATUS" == "PAUSED" ]]; then
      echo "Service is already paused."
      exit 0
    fi

    if [[ "$CURRENT_STATUS" != "RUNNING" ]]; then
      echo "ERROR: Service is '$CURRENT_STATUS'. Can only pause a RUNNING service."
      exit 1
    fi

    echo "Pausing service..."
    aws apprunner pause-service \
      --service-arn "$SERVICE_ARN" \
      --profile "$AWS_PROFILE" \
      --region "$AWS_REGION" \
      --query "Service.Status" --output text

    echo ""
    echo "Pause initiated. Compute instances will be shut down."
    echo "While paused you are NOT billed for compute, only for storage."
    echo ""
    echo "Check status with:"
    echo "  $0 status"
    ;;

  resume)
    echo "============================================"
    echo "  Resuming App Runner Service"
    echo "============================================"
    echo ""
    echo "Service : $SERVICE_NAME"
    echo "Region  : $AWS_REGION"
    echo ""

    CURRENT_STATUS=$(aws apprunner describe-service \
      --service-arn "$SERVICE_ARN" \
      --profile "$AWS_PROFILE" \
      --region "$AWS_REGION" \
      --query "Service.Status" --output text)

    if [[ "$CURRENT_STATUS" == "RUNNING" ]]; then
      echo "Service is already running."
      exit 0
    fi

    if [[ "$CURRENT_STATUS" != "PAUSED" ]]; then
      echo "ERROR: Service is '$CURRENT_STATUS'. Can only resume a PAUSED service."
      exit 1
    fi

    echo "Resuming service..."
    aws apprunner resume-service \
      --service-arn "$SERVICE_ARN" \
      --profile "$AWS_PROFILE" \
      --region "$AWS_REGION" \
      --query "Service.Status" --output text

    echo ""
    echo "Resume initiated. This may take a few minutes."
    echo ""
    echo "Check status with:"
    echo "  $0 status"
    ;;

  status)
    echo "============================================"
    echo "  App Runner Service Status"
    echo "============================================"
    echo ""
    echo "Service : $SERVICE_NAME"
    echo "Region  : $AWS_REGION"
    echo ""
    get_status
    echo ""
    ;;

  *)
    usage
    ;;
esac
