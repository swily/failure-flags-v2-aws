#!/bin/bash
set -e

REGION=${AWS_REGION:-us-west-2}
ENVIRONMENT=${ENVIRONMENT:-poc}

echo "=== Failure Flags ECS Proxy Deployment ==="
echo "Region: $REGION"
echo "Environment: $ENVIRONMENT"
echo ""

# Step 1: Store config in Parameter Store
echo "Step 1: Storing Gremlin config in AWS Parameter Store..."
bash ecs/scripts/store-config.sh

# Step 2: Initialize and apply Terraform (creates ECR)
echo ""
echo "Step 2: Initializing Terraform..."
cd ecs/terraform
terraform init

echo ""
echo "Step 3: Creating infrastructure (ECR repository)..."
terraform apply -target=aws_ecr_repository.app -auto-approve

# Get ECR repository URL
ECR_REPO=$(terraform output -raw ecr_repository_url)
echo "ECR Repository: $ECR_REPO"

# Step 4: Build and push Docker image
echo ""
echo "Step 4: Building and pushing Docker image..."
cd ../app

# Get ECR login
aws ecr get-login-password --region $REGION | \
  docker login --username AWS --password-stdin $(aws sts get-caller-identity --query Account --output text).dkr.ecr.$REGION.amazonaws.com

# Build and push
docker build -t ff-ecs-app:latest .
docker tag ff-ecs-app:latest $ECR_REPO:latest
docker push $ECR_REPO:latest

echo "✓ Image pushed to $ECR_REPO:latest"

# Step 5: Deploy full infrastructure
echo ""
echo "Step 5: Deploying full infrastructure..."
cd ../terraform
terraform apply -auto-approve

echo ""
echo "=== Deployment Complete ==="
echo ""
echo "NLB DNS: $(terraform output -raw nlb_dns_name)"
echo ""
echo "View logs:"
echo "  App:     aws logs tail $(terraform output -raw app_log_group) --follow --region $REGION"
echo "  Sidecar: aws logs tail $(terraform output -raw sidecar_log_group) --follow --region $REGION"
echo ""
echo "Test endpoint:"
echo "  curl http://$(terraform output -raw nlb_dns_name)/health"
echo ""
echo "Wait 2-3 minutes for tasks to start and register with NLB..."
