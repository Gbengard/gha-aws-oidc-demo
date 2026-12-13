#!/usr/bin/env bash
# Usage: bash tools/empty-bucket.sh
set -euo pipefail
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
BUCKET="gha-oidc-demo-${ACCOUNT_ID}-us-east-1"
if aws s3api head-bucket --bucket "$BUCKET" 2>/dev/null; then
  aws s3 rm "s3://${BUCKET}" --recursive
  echo "Emptied ${BUCKET}"
else
  echo "Bucket ${BUCKET} not found. Nothing to empty."
fi
