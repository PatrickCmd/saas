#!/usr/bin/env bash
set -euo pipefail

AWS_PROFILE="patrickcmd"
ALERT_EMAIL="${BUDGET_ALERT_EMAIL:-}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

if [[ -f "$PROJECT_ROOT/.env" ]]; then
  set -a
  source "$PROJECT_ROOT/.env"
  set +a
fi

ACCOUNT_ID="${AWS_ACCOUNT_ID:?Set AWS_ACCOUNT_ID in .env}"

if [[ -z "$ALERT_EMAIL" ]]; then
  read -p "Enter email for budget alerts: " ALERT_EMAIL
fi

if [[ -z "$ALERT_EMAIL" ]]; then
  echo "ERROR: Email address is required."
  exit 1
fi

echo "============================================"
echo "  AWS Budget Alerts Setup"
echo "============================================"
echo ""
echo "Account  : $ACCOUNT_ID"
echo "Profile  : $AWS_PROFILE"
echo "Email    : $ALERT_EMAIL"
echo ""

if ! command -v aws &>/dev/null; then
  echo "ERROR: AWS CLI is not installed."
  exit 1
fi

create_budget() {
  local name="$1"
  local amount="$2"

  EXISTING=$(aws budgets describe-budget \
    --account-id "$ACCOUNT_ID" \
    --budget-name "$name" \
    --profile "$AWS_PROFILE" \
    --query "Budget.BudgetName" --output text 2>/dev/null || true)

  if [[ "$EXISTING" == "$name" ]]; then
    echo "  '$name' already exists — skipping."
    return
  fi

  local budget_json
  budget_json=$(cat <<EOF
{
  "BudgetName": "${name}",
  "BudgetType": "COST",
  "TimeUnit": "MONTHLY",
  "BudgetLimit": {
    "Amount": "${amount}",
    "Unit": "USD"
  }
}
EOF
)

  local notifications_json
  notifications_json=$(cat <<EOF
[
  {
    "Notification": {
      "NotificationType": "ACTUAL",
      "ComparisonOperator": "GREATER_THAN",
      "Threshold": 85,
      "ThresholdType": "PERCENTAGE"
    },
    "Subscribers": [{ "SubscriptionType": "EMAIL", "Address": "${ALERT_EMAIL}" }]
  },
  {
    "Notification": {
      "NotificationType": "ACTUAL",
      "ComparisonOperator": "GREATER_THAN",
      "Threshold": 100,
      "ThresholdType": "PERCENTAGE"
    },
    "Subscribers": [{ "SubscriptionType": "EMAIL", "Address": "${ALERT_EMAIL}" }]
  },
  {
    "Notification": {
      "NotificationType": "FORECASTED",
      "ComparisonOperator": "GREATER_THAN",
      "Threshold": 100,
      "ThresholdType": "PERCENTAGE"
    },
    "Subscribers": [{ "SubscriptionType": "EMAIL", "Address": "${ALERT_EMAIL}" }]
  }
]
EOF
)

  aws budgets create-budget \
    --account-id "$ACCOUNT_ID" \
    --budget "$budget_json" \
    --notifications-with-subscribers "$notifications_json" \
    --profile "$AWS_PROFILE"

  echo "  '$name' created (\$${amount}/month)."
}

echo "Creating budgets..."
echo ""
create_budget "early-warning"  "1"
create_budget "caution-budget" "5"
create_budget "stop-budget"    "10"

echo ""
echo "============================================"
echo "  Budget alerts configured!"
echo "============================================"
echo ""
echo "Each budget will notify $ALERT_EMAIL when:"
echo "  - Actual spend hits 85% of limit"
echo "  - Actual spend hits 100% of limit"
echo "  - Forecasted spend is expected to hit 100%"
echo ""
echo "Budgets:"
echo "  early-warning  :  \$1/month"
echo "  caution-budget :  \$5/month"
echo "  stop-budget    : \$10/month"
echo ""
echo "If you hit \$10, pause your App Runner service:"
echo "  ./bin/apprunner-pause-resume.sh pause"
echo ""
