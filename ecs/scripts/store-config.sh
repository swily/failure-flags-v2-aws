#!/bin/bash
set -e

REGION=${AWS_REGION:-us-west-2}
PARAMETER_NAME="/gremlin/failure-flags-config"

echo "=== Storing Gremlin Config in AWS Parameter Store ==="
echo "Region: $REGION"
echo "Parameter: $PARAMETER_NAME"
echo ""

# Check if config file exists
if [ ! -f "ecs/config/ff-config.yaml" ]; then
  echo "ERROR: Config file not found at ecs/config/ff-config.yaml"
  exit 1
fi

# Store in Parameter Store
aws ssm put-parameter \
  --name "$PARAMETER_NAME" \
  --type "SecureString" \
  --value file://ecs/config/ff-config.yaml \
  --description "Gremlin Failure Flags Sidecar Configuration for ECS" \
  --region "$REGION" \
  --overwrite

ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
ARN="arn:aws:ssm:$REGION:$ACCOUNT_ID:parameter$PARAMETER_NAME"

echo ""
echo "✓ Config stored successfully!"
echo ""
echo "Parameter ARN:"
echo "  $ARN"
echo ""
echo "To retrieve:"
echo "  aws ssm get-parameter --name $PARAMETER_NAME --with-decryption --region $REGION"
