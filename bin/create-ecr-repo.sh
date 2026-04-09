#!/usr/bin/env bash
set -euo pipefail

REPO_NAME="consultation-app"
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
echo "  AWS ECR Repository Setup"
echo "============================================"
echo ""
echo "Repository name : $REPO_NAME"
echo "Region          : $AWS_REGION"
echo "Profile         : $AWS_PROFILE"
echo "Account ID      : ${AWS_ACCOUNT_ID:-not set}"
echo ""

if ! command -v aws &>/dev/null; then
  echo "ERROR: AWS CLI is not installed."
  echo "Install it from https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html"
  exit 1
fi

echo "Checking AWS credentials..."
if ! aws sts get-caller-identity --region "$AWS_REGION" --profile "$AWS_PROFILE" &>/dev/null; then
  echo "ERROR: AWS credentials are not configured or are invalid."
  echo "Run 'aws configure' or set AWS_ACCESS_KEY_ID and AWS_SECRET_ACCESS_KEY."
  exit 1
fi
echo "AWS credentials OK."
echo ""

EXISTING=$(aws ecr describe-repositories \
  --repository-names "$REPO_NAME" \
  --region "$AWS_REGION" \
  --profile "$AWS_PROFILE" 2>/dev/null || true)

if echo "$EXISTING" | grep -q "repositoryUri"; then
  REPO_URI=$(echo "$EXISTING" | grep -o '"repositoryUri": "[^"]*"' | cut -d'"' -f4)
  echo "Repository '$REPO_NAME' already exists:"
  echo "  URI: $REPO_URI"
  echo ""
  echo "No changes made."
  exit 0
fi

echo "Creating private ECR repository '$REPO_NAME'..."
CREATE_OUTPUT=$(aws ecr create-repository \
  --repository-name "$REPO_NAME" \
  --region "$AWS_REGION" \
  --profile "$AWS_PROFILE" \
  --image-tag-mutability MUTABLE \
  --image-scanning-configuration scanOnPush=true)

REPO_URI=$(echo "$CREATE_OUTPUT" | grep -o '"repositoryUri": "[^"]*"' | cut -d'"' -f4)

echo ""
echo "============================================"
echo "  Repository created successfully!"
echo "============================================"
echo ""
echo "Repository URI: $REPO_URI"
echo ""
echo "Next steps:"
echo "  1. Authenticate Docker to ECR:"
echo "     aws ecr get-login-password --region $AWS_REGION --profile $AWS_PROFILE | docker login --username AWS --password-stdin $REPO_URI"
echo ""
echo "  2. Tag your Docker image:"
echo "     docker tag consultation-app:latest $REPO_URI:latest"
echo ""
echo "  3. Push the image:"
echo "     docker push $REPO_URI:latest"
echo ""
