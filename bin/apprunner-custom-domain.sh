#!/usr/bin/env bash
set -euo pipefail

SERVICE_NAME="consultation-app-service"
DOMAIN_NAME="healthapp.patrickcmd.dev"
HOSTED_ZONE_DOMAIN="patrickcmd.dev"
DEFAULT_REGION="us-east-1"
AWS_PROFILE="patrickcmd"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

if [[ -f "$PROJECT_ROOT/.env" ]]; then
  set -a
  source "$PROJECT_ROOT/.env"
  set +a
fi

AWS_REGION="${DEFAULT_AWS_REGION:-$DEFAULT_REGION}"

usage() {
  echo "Usage: $0 <link|unlink|status>"
  echo ""
  echo "Commands:"
  echo "  link   - Associate $DOMAIN_NAME with the App Runner service and create Route53 records"
  echo "  unlink - Disassociate the custom domain and remove Route53 records"
  echo "  status - Check custom domain association and validation status"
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

# --------------- Helper functions ---------------

get_service_arn() {
  aws apprunner list-services \
    --profile "$AWS_PROFILE" \
    --region "$AWS_REGION" \
    --query "ServiceSummaryList[?ServiceName=='${SERVICE_NAME}'].ServiceArn | [0]" \
    --output text 2>/dev/null
}

get_hosted_zone_id() {
  aws route53 list-hosted-zones-by-name \
    --dns-name "$HOSTED_ZONE_DOMAIN" \
    --profile "$AWS_PROFILE" \
    --query "HostedZones[?Name=='${HOSTED_ZONE_DOMAIN}.'].Id | [0]" \
    --output text 2>/dev/null
}

get_dns_target() {
  local service_arn="$1"
  aws apprunner describe-custom-domains \
    --service-arn "$service_arn" \
    --profile "$AWS_PROFILE" \
    --region "$AWS_REGION" \
    --query "DNSTarget" --output text 2>/dev/null
}

is_domain_associated() {
  local service_arn="$1"
  local status
  status=$(aws apprunner describe-custom-domains \
    --service-arn "$service_arn" \
    --profile "$AWS_PROFILE" \
    --region "$AWS_REGION" \
    --query "CustomDomains[?DomainName=='${DOMAIN_NAME}'].Status | [0]" \
    --output text 2>/dev/null || true)
  if [[ -n "$status" && "$status" != "None" && "$status" != "null" ]]; then
    echo "$status"
  fi
}

upsert_route53_record() {
  local zone_id="$1" record_name="$2" record_type="$3" record_value="$4"
  local change_batch
  change_batch=$(cat <<EOF
{
  "Comment": "App Runner custom domain for ${DOMAIN_NAME}",
  "Changes": [
    {
      "Action": "UPSERT",
      "ResourceRecordSet": {
        "Name": "${record_name}",
        "Type": "${record_type}",
        "TTL": 300,
        "ResourceRecords": [
          { "Value": "${record_value}" }
        ]
      }
    }
  ]
}
EOF
)
  aws route53 change-resource-record-sets \
    --hosted-zone-id "$zone_id" \
    --change-batch "$change_batch" \
    --profile "$AWS_PROFILE" \
    --output text >/dev/null 2>&1
}

delete_route53_record() {
  local zone_id="$1" record_name="$2" record_type="$3" record_value="$4"
  local change_batch
  change_batch=$(cat <<EOF
{
  "Comment": "Remove App Runner record for ${DOMAIN_NAME}",
  "Changes": [
    {
      "Action": "DELETE",
      "ResourceRecordSet": {
        "Name": "${record_name}",
        "Type": "${record_type}",
        "TTL": 300,
        "ResourceRecords": [
          { "Value": "${record_value}" }
        ]
      }
    }
  ]
}
EOF
)
  aws route53 change-resource-record-sets \
    --hosted-zone-id "$zone_id" \
    --change-batch "$change_batch" \
    --profile "$AWS_PROFILE" \
    --output text >/dev/null 2>&1 || true
}

# --------------- Resolve service & zone ---------------

SERVICE_ARN=$(get_service_arn)
if [[ -z "$SERVICE_ARN" || "$SERVICE_ARN" == "None" ]]; then
  echo "ERROR: App Runner service '$SERVICE_NAME' not found in $AWS_REGION."
  exit 1
fi

HOSTED_ZONE_ID=$(get_hosted_zone_id)
if [[ -z "$HOSTED_ZONE_ID" || "$HOSTED_ZONE_ID" == "None" ]]; then
  echo "ERROR: Route53 hosted zone for '$HOSTED_ZONE_DOMAIN' not found."
  exit 1
fi
# Strip /hostedzone/ prefix if present
HOSTED_ZONE_ID="${HOSTED_ZONE_ID##*/}"

echo "Service ARN  : $SERVICE_ARN"
echo "Hosted Zone  : $HOSTED_ZONE_ID ($HOSTED_ZONE_DOMAIN)"
echo ""

# --------------- Commands ---------------

case "$ACTION" in
  link)
    echo "============================================"
    echo "  Link ${DOMAIN_NAME} to App Runner"
    echo "============================================"
    echo ""

    EXISTING_STATUS=$(is_domain_associated "$SERVICE_ARN")
    if [[ -n "$EXISTING_STATUS" ]]; then
      echo "Domain '$DOMAIN_NAME' is already associated (status: $EXISTING_STATUS)."
      if [[ "$EXISTING_STATUS" == "ACTIVE" ]]; then
        echo "Nothing to do. Visit: https://$DOMAIN_NAME"
        exit 0
      fi
      echo "Proceeding to ensure Route53 records are in place..."
      echo ""
    else
      echo "Step 1/3: Associating custom domain with App Runner..."
      aws apprunner associate-custom-domain \
        --service-arn "$SERVICE_ARN" \
        --domain-name "$DOMAIN_NAME" \
        --no-enable-www-subdomain \
        --profile "$AWS_PROFILE" \
        --region "$AWS_REGION" >/dev/null
      echo "  Done."
      echo ""

      echo "  Waiting 5s for association to initialize..."
      sleep 5
    fi

    echo "Step 2/3: Creating Route53 certificate validation records..."
    VALIDATION_RECORDS=$(aws apprunner describe-custom-domains \
      --service-arn "$SERVICE_ARN" \
      --profile "$AWS_PROFILE" \
      --region "$AWS_REGION" \
      --query "CustomDomains[?DomainName=='${DOMAIN_NAME}'].CertificateValidationRecords[]" \
      --output json 2>/dev/null)

    RECORD_COUNT=$(echo "$VALIDATION_RECORDS" | python3 -c "import sys,json; print(len(json.load(sys.stdin)))" 2>/dev/null || echo "0")

    for i in $(seq 0 $((RECORD_COUNT - 1))); do
      VNAME=$(echo "$VALIDATION_RECORDS" | python3 -c "import sys,json; r=json.load(sys.stdin)[$i]; print(r['Name'])")
      VVALUE=$(echo "$VALIDATION_RECORDS" | python3 -c "import sys,json; r=json.load(sys.stdin)[$i]; print(r['Value'])")
      echo "  CNAME: $VNAME -> $VVALUE"
      upsert_route53_record "$HOSTED_ZONE_ID" "$VNAME" "CNAME" "$VVALUE"
    done
    echo "  Created $RECORD_COUNT validation record(s)."
    echo ""

    echo "Step 3/3: Creating Route53 CNAME for $DOMAIN_NAME..."
    DNS_TARGET=$(get_dns_target "$SERVICE_ARN")
    echo "  CNAME: $DOMAIN_NAME -> $DNS_TARGET"
    upsert_route53_record "$HOSTED_ZONE_ID" "$DOMAIN_NAME" "CNAME" "$DNS_TARGET"
    echo "  Done."
    echo ""

    echo "============================================"
    echo "  Domain linking initiated!"
    echo "============================================"
    echo ""
    echo "Certificate validation takes a few minutes."
    echo "Check progress with:"
    echo "  $0 status"
    echo ""
    echo "Once active, visit:"
    echo "  https://$DOMAIN_NAME"
    echo ""
    ;;

  unlink)
    echo "============================================"
    echo "  Unlink ${DOMAIN_NAME} from App Runner"
    echo "============================================"
    echo ""

    EXISTING_STATUS=$(is_domain_associated "$SERVICE_ARN")
    if [[ -z "$EXISTING_STATUS" ]]; then
      echo "Domain '$DOMAIN_NAME' is not associated with the service."
      exit 0
    fi

    read -p "Remove '$DOMAIN_NAME' from the App Runner service? (y/N) " -n 1 -r
    echo ""
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
      echo "Cancelled."
      exit 0
    fi
    echo ""

    echo "Step 1/3: Collecting existing Route53 records to clean up..."
    DNS_TARGET=$(get_dns_target "$SERVICE_ARN")
    VALIDATION_RECORDS=$(aws apprunner describe-custom-domains \
      --service-arn "$SERVICE_ARN" \
      --profile "$AWS_PROFILE" \
      --region "$AWS_REGION" \
      --query "CustomDomains[?DomainName=='${DOMAIN_NAME}'].CertificateValidationRecords[]" \
      --output json 2>/dev/null)
    echo "  Done."
    echo ""

    echo "Step 2/3: Disassociating custom domain from App Runner..."
    aws apprunner disassociate-custom-domain \
      --service-arn "$SERVICE_ARN" \
      --domain-name "$DOMAIN_NAME" \
      --profile "$AWS_PROFILE" \
      --region "$AWS_REGION" >/dev/null
    echo "  Done."
    echo ""

    echo "Step 3/3: Removing Route53 records..."

    if [[ -n "$DNS_TARGET" && "$DNS_TARGET" != "None" ]]; then
      echo "  Deleting CNAME: $DOMAIN_NAME -> $DNS_TARGET"
      delete_route53_record "$HOSTED_ZONE_ID" "$DOMAIN_NAME" "CNAME" "$DNS_TARGET"
    fi

    RECORD_COUNT=$(echo "$VALIDATION_RECORDS" | python3 -c "import sys,json; print(len(json.load(sys.stdin)))" 2>/dev/null || echo "0")
    for i in $(seq 0 $((RECORD_COUNT - 1))); do
      VNAME=$(echo "$VALIDATION_RECORDS" | python3 -c "import sys,json; r=json.load(sys.stdin)[$i]; print(r['Name'])")
      VVALUE=$(echo "$VALIDATION_RECORDS" | python3 -c "import sys,json; r=json.load(sys.stdin)[$i]; print(r['Value'])")
      echo "  Deleting CNAME: $VNAME"
      delete_route53_record "$HOSTED_ZONE_ID" "$VNAME" "CNAME" "$VVALUE"
    done
    echo "  Done."
    echo ""

    echo "============================================"
    echo "  Domain unlinked!"
    echo "============================================"
    echo ""
    echo "The domain $DOMAIN_NAME is no longer associated."
    echo "Your service is still accessible at its default App Runner URL."
    echo ""
    ;;

  status)
    echo "============================================"
    echo "  Custom Domain Status"
    echo "============================================"
    echo ""

    EXISTING_STATUS=$(is_domain_associated "$SERVICE_ARN")
    if [[ -z "$EXISTING_STATUS" ]]; then
      echo "Domain '$DOMAIN_NAME' is not associated with this service."
      exit 0
    fi

    aws apprunner describe-custom-domains \
      --service-arn "$SERVICE_ARN" \
      --profile "$AWS_PROFILE" \
      --region "$AWS_REGION" \
      --query "{DNSTarget:DNSTarget,Domain:CustomDomains[?DomainName=='${DOMAIN_NAME}']|[0].{Name:DomainName,Status:Status},ValidationRecords:CustomDomains[?DomainName=='${DOMAIN_NAME}'].CertificateValidationRecords[]}" \
      --output table
    echo ""

    if [[ "$EXISTING_STATUS" == "ACTIVE" ]]; then
      echo "Domain is active! Visit: https://$DOMAIN_NAME"
    elif [[ "$EXISTING_STATUS" == "PENDING_CERTIFICATE_DNS_VALIDATION" ]]; then
      echo "Waiting for certificate validation. This usually takes 2-5 minutes."
      echo "Re-run '$0 status' to check again."
    else
      echo "Current status: $EXISTING_STATUS"
    fi
    echo ""
    ;;

  *)
    usage
    ;;
esac
