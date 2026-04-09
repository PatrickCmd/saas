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
ECR_URI="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"
IMAGE_URI="${ECR_URI}/${REPO_NAME}:latest"

echo "============================================"
echo "  Build & Push to AWS ECR"
echo "============================================"
echo ""
echo "Repository : $REPO_NAME"
echo "Region     : $AWS_REGION"
echo "Profile    : $AWS_PROFILE"
echo "ECR URI    : $ECR_URI"
echo "Image      : $IMAGE_URI"
echo ""

if ! command -v aws &>/dev/null; then
  echo "ERROR: AWS CLI is not installed."
  exit 1
fi

if ! command -v docker &>/dev/null; then
  echo "ERROR: Docker is not installed or not running."
  exit 1
fi

# Step 1: Authenticate Docker to ECR
echo "Step 1/4: Authenticating Docker to ECR..."
aws ecr get-login-password \
  --region "$AWS_REGION" \
  --profile "$AWS_PROFILE" \
| docker login --username AWS --password-stdin "$ECR_URI"
echo ""

# Step 2: Build for linux/amd64 (required for App Runner, especially on Apple Silicon)
echo "Step 2/4: Building Docker image (linux/amd64)..."
docker build \
  --platform linux/amd64 \
  --build-arg NEXT_PUBLIC_CLERK_PUBLISHABLE_KEY="$NEXT_PUBLIC_CLERK_PUBLISHABLE_KEY" \
  -t "$REPO_NAME" \
  "$PROJECT_ROOT"
echo ""

# Step 3: Tag the image for ECR
echo "Step 3/4: Tagging image as $IMAGE_URI..."
docker tag "${REPO_NAME}:latest" "$IMAGE_URI"
echo ""

# Step 4: Push to ECR
echo "Step 4/4: Pushing image to ECR..."
docker push "$IMAGE_URI"
echo ""

echo "============================================"
echo "  Push complete!"
echo "============================================"
echo ""
echo "Image URI: $IMAGE_URI"
echo ""
echo "You can verify in the AWS Console:"
echo "  https://${AWS_REGION}.console.aws.amazon.com/ecr/repositories/${REPO_NAME}"
echo ""
