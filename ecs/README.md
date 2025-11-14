# Failure Flags ECS Proxy Deployment

## Overview
This deployment demonstrates **Gremlin Failure Flags via Proxy** on AWS ECS Fargate with **zero code changes**. The Gremlin sidecar intercepts HTTP traffic automatically.

## Architecture

### Traffic Flow
```
Internet → NLB:80 → Sidecar:5035 (ingress proxy) → App:9080
App:9080 → Sidecar:5034 (dependency proxy) → External APIs
```

### Components
- **Application**: Simple Express.js API (no Gremlin SDK)
- **Gremlin Sidecar**: Intercepts HTTP traffic via proxy
- **Config**: Stored in AWS Parameter Store
- **Load Balancer**: Network Load Balancer routes to ingress proxy

## Prerequisites

- AWS CLI configured
- Docker installed
- Terraform installed
- jq (for testing)

## Quick Start

### 1. Store Config in Parameter Store
```bash
cd /Users/seanwiley/failure-flags-v2-poc
bash ecs/scripts/store-config.sh
```

### 2. Deploy Everything
```bash
bash ecs/scripts/deploy.sh
```

This will:
- Store Gremlin config in Parameter Store
- Create ECR repository
- Build and push Docker image
- Deploy VPC, ECS cluster, NLB, and service

### 3. Test the Deployment
```bash
# Wait 2-3 minutes for tasks to start
bash ecs/scripts/test.sh
```

## Manual Deployment Steps

### Step 1: Store Config
```bash
bash ecs/scripts/store-config.sh
```

### Step 2: Initialize Terraform
```bash
cd ecs/terraform
terraform init
```

### Step 3: Create ECR Repository
```bash
terraform apply -target=aws_ecr_repository.app -auto-approve
```

### Step 4: Build and Push Docker Image
```bash
cd ../app

# Get ECR login
aws ecr get-login-password --region us-west-2 | \
  docker login --username AWS --password-stdin $(aws sts get-caller-identity --query Account --output text).dkr.ecr.us-west-2.amazonaws.com

# Get repository URL
cd ../terraform
ECR_REPO=$(terraform output -raw ecr_repository_url)

# Build and push
cd ../app
docker build -t ff-ecs-app:latest .
docker tag ff-ecs-app:latest $ECR_REPO:latest
docker push $ECR_REPO:latest
```

### Step 5: Deploy Infrastructure
```bash
cd ../terraform
terraform apply -auto-approve
```

## Viewing Logs

### Application Logs
```bash
aws logs tail /ecs/ff-app-poc --follow --region us-west-2
```

### Sidecar Logs
```bash
aws logs tail /ecs/failure-flags-sidecar-poc --follow --region us-west-2
```

### Check Task Status
```bash
aws ecs describe-services \
  --cluster ff-ecs-cluster-poc \
  --services ff-ecs-service-poc \
  --region us-west-2
```

## Automatically Created Failure Flags

Once traffic flows through your service, Gremlin automatically creates these failure flags:

- **`ingress`** - All incoming requests
- **`http-ingress`** - HTTP-specific inbound behavior
- **`response`** - Outbound responses
- **`dependency-<hostname>`** - One per external dependency

Check them in the Gremlin UI: https://app.gremlin.com/failure-flags/services

## Configuration

### Current Setup (Phase 1)
- Config file: `ecs/config/ff-config.yaml`
- Stored in: AWS Parameter Store
- Retrieved via: `GREMLIN_CONFIG_ARN` environment variable

### Future (Phase 2)
Will migrate to environment variables only (no config file).

## Testing

### Health Check
```bash
NLB_DNS=$(cd ecs/terraform && terraform output -raw nlb_dns_name)
curl http://$NLB_DNS/health
```

### POST Message
```bash
curl -X POST http://$NLB_DNS/message \
  -H "Content-Type: application/json" \
  -d '{"message": "Hello from ECS"}'
```

### GET Message
```bash
curl "http://$NLB_DNS/message?id=<id-from-post>"
```

## Troubleshooting

### Tasks Not Starting
```bash
# Check service events
aws ecs describe-services \
  --cluster ff-ecs-cluster-poc \
  --services ff-ecs-service-poc \
  --region us-west-2 \
  --query 'services[0].events[0:5]'

# Check task status
aws ecs list-tasks \
  --cluster ff-ecs-cluster-poc \
  --service-name ff-ecs-service-poc \
  --region us-west-2
```

### Sidecar Not Starting
Check sidecar logs for config issues:
```bash
aws logs tail /ecs/failure-flags-sidecar-poc --since 10m --region us-west-2
```

Common issues:
- Invalid Parameter Store ARN
- Missing IAM permissions
- Invalid Gremlin credentials

### No Failure Flags in Gremlin UI
1. Verify sidecar connected: Check logs for "connected to Gremlin"
2. Generate traffic: Make HTTP requests to your service
3. Wait 1-2 minutes for flags to appear
4. Check service name matches: `ff-ecs-app-poc`

### Health Checks Failing
```bash
# Check target group health
aws elbv2 describe-target-health \
  --target-group-arn $(cd ecs/terraform && terraform output -raw target_group_arn) \
  --region us-west-2
```

## Cleanup

```bash
cd ecs/terraform
terraform destroy -auto-approve

# Delete Parameter Store config
aws ssm delete-parameter \
  --name /gremlin/failure-flags-config \
  --region us-west-2
```

## Next Steps

1. **Test Failure Injection**: Create experiments in Gremlin UI
2. **Monitor Logs**: Watch sidecar logs during experiments
3. **Migrate to Env Vars**: Phase 2 - remove config file, use only environment variables
4. **Add More Services**: Deploy additional services with sidecars

## Resources

- [Gremlin Failure Flags Proxy Docs](https://www.gremlin.com/docs/using-failure-flags-by-proxy)
- [Gremlin ECS Docs](https://www.gremlin.com/docs/failure-flags-ecs)
- [Troubleshooting Guide](https://github.com/gremlin/failure-flags-examples/blob/main/docs/troubleshooting-guide.md)
