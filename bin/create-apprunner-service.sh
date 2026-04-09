#!/usr/bin/env bash
set -euo pipefail

REPO_NAME="consultation-app"
SERVICE_NAME="consultation-app-service"
DEFAULT_REGION="us-east-1"
AWS_PROFILE="aiengineer"
ECR_ACCESS_ROLE_NAME="AppRunnerECRAccessRole"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

if [[ -f "$PROJECT_ROOT/.env" ]]; then
  set -a
  source "$PROJECT_ROOT/.env"
  set +a
fi

AWS_REGION="${DEFAULT_AWS_REGION:-$DEFAULT_REGION}"
ECR_IMAGE="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com/${REPO_NAME}:latest"

echo "============================================"
echo "  AWS App Runner Service Setup"
echo "============================================"
echo ""
echo "Service name : $SERVICE_NAME"
echo "Image        : $ECR_IMAGE"
echo "Region       : $AWS_REGION"
echo "Profile      : $AWS_PROFILE"
echo ""

if ! command -v aws &>/dev/null; then
  echo "ERROR: AWS CLI is not installed."
  exit 1
fi

# -----------------------------------------------
# Step 1: Create or reuse the ECR access IAM role
# -----------------------------------------------
echo "Step 1/4: Setting up ECR access role..."

ROLE_ARN=$(aws iam get-role \
  --role-name "$ECR_ACCESS_ROLE_NAME" \
  --profile "$AWS_PROFILE" \
  --query "Role.Arn" --output text 2>/dev/null || true)

if [[ -z "$ROLE_ARN" || "$ROLE_ARN" == "None" ]]; then
  echo "  Creating IAM role '$ECR_ACCESS_ROLE_NAME'..."

  TRUST_POLICY=$(cat <<'POLICY'
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": { "Service": "build.apprunner.amazonaws.com" },
      "Action": "sts:AssumeRole"
    }
  ]
}
POLICY
)

  ROLE_ARN=$(aws iam create-role \
    --role-name "$ECR_ACCESS_ROLE_NAME" \
    --assume-role-policy-document "$TRUST_POLICY" \
    --profile "$AWS_PROFILE" \
    --query "Role.Arn" --output text)

  aws iam attach-role-policy \
    --role-name "$ECR_ACCESS_ROLE_NAME" \
    --policy-arn "arn:aws:iam::aws:policy/service-role/AWSAppRunnerServicePolicyForECRAccess" \
    --profile "$AWS_PROFILE"

  echo "  Waiting 10s for IAM role propagation..."
  sleep 10
else
  echo "  Role already exists: $ROLE_ARN"
fi
echo ""

# -----------------------------------------------
# Step 2: Create auto-scaling configuration (1/1)
# -----------------------------------------------
echo "Step 2/4: Setting up auto-scaling configuration..."

AUTOSCALE_NAME="consult-app-autoscale"

AUTOSCALE_ARN=$(aws apprunner list-auto-scaling-configurations \
  --profile "$AWS_PROFILE" \
  --region "$AWS_REGION" \
  --query "AutoScalingConfigurationSummaryList[?AutoScalingConfigurationName=='${AUTOSCALE_NAME}'] | [0].AutoScalingConfigurationArn" \
  --output text 2>/dev/null || true)

if [[ -z "$AUTOSCALE_ARN" || "$AUTOSCALE_ARN" == "None" ]]; then
  echo "  Creating auto-scaling config (min=1, max=1)..."
  AUTOSCALE_ARN=$(aws apprunner create-auto-scaling-configuration \
    --auto-scaling-configuration-name "$AUTOSCALE_NAME" \
    --min-size 1 \
    --max-size 1 \
    --profile "$AWS_PROFILE" \
    --region "$AWS_REGION" \
    --query "AutoScalingConfiguration.AutoScalingConfigurationArn" --output text)
else
  echo "  Auto-scaling config already exists."
fi
echo "  ARN: $AUTOSCALE_ARN"
echo ""

# -----------------------------------------------
# Step 3: Check if service already exists
# -----------------------------------------------
echo "Step 3/4: Checking for existing service..."

EXISTING_ARN=$(aws apprunner list-services \
  --profile "$AWS_PROFILE" \
  --region "$AWS_REGION" \
  --query "ServiceSummaryList[?ServiceName=='${SERVICE_NAME}'].ServiceArn | [0]" \
  --output text 2>/dev/null || true)

if [[ -n "$EXISTING_ARN" && "$EXISTING_ARN" != "None" ]]; then
  echo "  Service '$SERVICE_NAME' already exists:"
  echo "  ARN: $EXISTING_ARN"

  SERVICE_URL=$(aws apprunner describe-service \
    --service-arn "$EXISTING_ARN" \
    --profile "$AWS_PROFILE" \
    --region "$AWS_REGION" \
    --query "Service.ServiceUrl" --output text 2>/dev/null || true)

  if [[ -n "$SERVICE_URL" && "$SERVICE_URL" != "None" ]]; then
    echo "  URL: https://$SERVICE_URL"
  fi
  echo ""
  echo "No changes made. Delete the existing service first if you want to recreate it."
  exit 0
fi
echo "  No existing service found. Creating..."
echo ""

# -----------------------------------------------
# Step 4: Create the App Runner service
# -----------------------------------------------
echo "Step 4/4: Creating App Runner service..."

INPUT_JSON=$(cat <<EOF
{
  "ServiceName": "${SERVICE_NAME}",
  "SourceConfiguration": {
    "AuthenticationConfiguration": {
      "AccessRoleArn": "${ROLE_ARN}"
    },
    "AutoDeploymentsEnabled": false,
    "ImageRepository": {
      "ImageIdentifier": "${ECR_IMAGE}",
      "ImageRepositoryType": "ECR",
      "ImageConfiguration": {
        "Port": "8000",
        "RuntimeEnvironmentVariables": {
          "CLERK_SECRET_KEY": "${CLERK_SECRET_KEY}",
          "CLERK_JWKS_URL": "${CLERK_JWKS_URL}",
          "OPENAI_API_KEY": "${OPENAI_API_KEY}"
        }
      }
    }
  },
  "InstanceConfiguration": {
    "Cpu": "0.25 vCPU",
    "Memory": "0.5 GB"
  },
  "HealthCheckConfiguration": {
    "Protocol": "HTTP",
    "Path": "/health",
    "Interval": 20,
    "Timeout": 5,
    "HealthyThreshold": 2,
    "UnhealthyThreshold": 5
  },
  "AutoScalingConfigurationArn": "${AUTOSCALE_ARN}"
}
EOF
)

CREATE_OUTPUT=$(aws apprunner create-service \
  --cli-input-json "$INPUT_JSON" \
  --profile "$AWS_PROFILE" \
  --region "$AWS_REGION")

SERVICE_ARN=$(echo "$CREATE_OUTPUT" | grep -o '"ServiceArn": "[^"]*"' | head -1 | cut -d'"' -f4)
SERVICE_ID=$(echo "$CREATE_OUTPUT" | grep -o '"ServiceId": "[^"]*"' | head -1 | cut -d'"' -f4)
SERVICE_URL=$(echo "$CREATE_OUTPUT" | grep -o '"ServiceUrl": "[^"]*"' | head -1 | cut -d'"' -f4)

echo ""
echo "============================================"
echo "  Service creation initiated!"
echo "============================================"
echo ""
echo "Service ARN : $SERVICE_ARN"
echo "Service ID  : $SERVICE_ID"
echo "Service URL : https://$SERVICE_URL"
echo ""
echo "The service takes 5-10 minutes to deploy."
echo "Monitor progress with:"
echo "  aws apprunner describe-service --service-arn \"$SERVICE_ARN\" --profile $AWS_PROFILE --region $AWS_REGION --query \"Service.Status\""
echo ""
echo "Once status is 'RUNNING', visit:"
echo "  https://$SERVICE_URL"
echo ""
