#!/usr/bin/env bash
# Prints what is left from the demo. It deletes only with --delete.
# The OIDC provider is never deleted here, it may be shared.
# Usage: bash tools/cleanup-leftovers.sh [--delete]
set -uo pipefail
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
BUCKET="gha-oidc-demo-${ACCOUNT_ID}-us-east-1"
ROLE="gha-oidc-demo-role"
PROVIDER="arn:aws:iam::${ACCOUNT_ID}:oidc-provider/token.actions.githubusercontent.com"

echo "Stack:"; aws cloudformation describe-stacks --stack-name gha-oidc-demo --region us-east-1 --query 'Stacks[0].StackStatus' --output text 2>&1 | tail -1
echo "Bucket:"; aws s3api head-bucket --bucket "$BUCKET" 2>&1 && echo "exists" || echo "not found"
echo "Role:"; aws iam get-role --role-name "$ROLE" --query 'Role.Arn' --output text 2>&1 | tail -1
echo "OIDC provider:"; aws iam get-open-id-connect-provider --open-id-connect-provider-arn "$PROVIDER" --query 'Url' --output text 2>&1 | tail -1

if [ "${1:-}" = "--delete" ]; then
  aws s3 rm "s3://${BUCKET}" --recursive 2>/dev/null
  aws s3api delete-bucket --bucket "$BUCKET" 2>/dev/null
  for p in $(aws iam list-role-policies --role-name "$ROLE" --query 'PolicyNames[]' --output text 2>/dev/null); do
    aws iam delete-role-policy --role-name "$ROLE" --policy-name "$p"
  done
  aws iam delete-role --role-name "$ROLE" 2>/dev/null
  echo "Deleted the bucket and the role if they existed. The OIDC provider was left alone."
fi
