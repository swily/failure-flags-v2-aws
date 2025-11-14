# Gremlin Failure Flags v2 - AWS Lambda with Parameter Store

**Complete Guide for Production Deployment**

## Overview

This guide demonstrates how to deploy Gremlin Failure Flags v2 in AWS Lambda using AWS Systems Manager Parameter Store for configuration management. This approach enables:

- ✅ Secure credential storage with encryption
- ✅ Configuration updates without Lambda redeployment
- ✅ Centralized configuration management
- ✅ Automatic credential rotation support

---

## Architecture

```
AWS Lambda Function
    ↓
Gremlin Layer v2 Extension
    ↓
Reads GREMLIN_CONFIG_ARN env var
    ↓
Calls SSM GetParameter API
    ↓
Loads YAML config from Parameter Store
    ↓
Registers with Gremlin API
    ↓
Intercepts function invocations
```

---

## Prerequisites

1. **Gremlin Account**
   - Team ID
   - Team Certificate (downloaded from Gremlin UI)
   - Team Private Key (downloaded from Gremlin UI)

2. **AWS Account**
   - Lambda function (Node.js 18.x or compatible runtime)
   - IAM permissions to create policies and parameters
   - AWS CLI configured

3. **Gremlin Lambda Layer**
   - Region-specific ARN from [Gremlin documentation](https://www.gremlin.com/docs/failure-flags-lambda)
   - Example: `arn:aws:lambda:us-west-2:044815399860:layer:gremlin-lambda-v2-x86_64:4`

---

## Step 1: Create Configuration File

Create a `config.yaml` file with your Gremlin credentials:

```yaml
## Enable debug output (recommended for initial setup)
debug: true

## Enable network tracing
trace: true

## Lambda proxy settings (REQUIRED for Failure Flags)
lambda_proxy_enabled: true
lambda_proxy_port: :5033

## Dependency proxy (REQUIRED for outbound call interception)
dependency_proxy_enabled: true
dependency_proxy_port: localhost:5034

## Failure Flags Service Labels
labels:
    env: production
    project: your-project-name
    region: us-west-2

## Gremlin Team ID
team_id: YOUR_TEAM_ID_HERE

## Gremlin Team Certificate
team_certificate: | 
  -----BEGIN CERTIFICATE-----
  YOUR_CERTIFICATE_CONTENT_HERE
  -----END CERTIFICATE-----

## Gremlin Team Private Key
team_private_key: | 
  -----BEGIN EC PRIVATE KEY-----
  YOUR_PRIVATE_KEY_CONTENT_HERE
  -----END EC PRIVATE KEY-----
```

**Important:** Replace placeholders with your actual Gremlin credentials.

---

## Step 2: Store Configuration in AWS Parameter Store

### Create SSM Parameter (Advanced Tier)

The configuration file will exceed the 4KB standard tier limit, so use Advanced tier:

```bash
aws ssm put-parameter \
  --name /gremlin/config/YOUR_FUNCTION_NAME \
  --type SecureString \
  --tier Advanced \
  --value "$(cat config.yaml)" \
  --region YOUR_REGION \
  --description "Gremlin Failure Flags configuration"
```

**Cost:** Advanced tier parameters cost $0.05/month per parameter.

### Verify Parameter Creation

```bash
# Check parameter exists
aws ssm describe-parameters \
  --parameter-filters "Key=Name,Values=/gremlin/config/YOUR_FUNCTION_NAME" \
  --region YOUR_REGION

# Verify content (first 200 chars)
aws ssm get-parameter \
  --name /gremlin/config/YOUR_FUNCTION_NAME \
  --region YOUR_REGION \
  --with-decryption \
  --query 'Parameter.Value' \
  --output text | head -c 200
```

---

## Step 3: Configure IAM Permissions

### Create IAM Policy for SSM Access

Create `ssm-policy.json`:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "GremlinConfigSSMAccess",
      "Effect": "Allow",
      "Action": [
        "ssm:GetParameter",
        "ssm:GetParameters"
      ],
      "Resource": "arn:aws:ssm:YOUR_REGION:YOUR_ACCOUNT_ID:parameter/gremlin/config/YOUR_FUNCTION_NAME"
    },
    {
      "Sid": "KMSDecryptForSSM",
      "Effect": "Allow",
      "Action": [
        "kms:Decrypt"
      ],
      "Resource": "*",
      "Condition": {
        "StringEquals": {
          "kms:ViaService": "ssm.YOUR_REGION.amazonaws.com"
        }
      }
    }
  ]
}
```

### Create and Attach Policy

```bash
# Create the policy
aws iam create-policy \
  --policy-name GremlinConfigSSMAccess-YOUR_FUNCTION_NAME \
  --policy-document file://ssm-policy.json \
  --description "Allows Lambda to read Gremlin config from SSM"

# Attach to Lambda execution role
aws iam attach-role-policy \
  --role-name YOUR_LAMBDA_EXECUTION_ROLE \
  --policy-arn arn:aws:iam::YOUR_ACCOUNT_ID:policy/GremlinConfigSSMAccess-YOUR_FUNCTION_NAME
```

---

## Step 4: Configure Lambda Function

### Add Gremlin Layer

```bash
aws lambda update-function-configuration \
  --function-name YOUR_FUNCTION_NAME \
  --region YOUR_REGION \
  --layers arn:aws:lambda:YOUR_REGION:044815399860:layer:gremlin-lambda-v2-x86_64:4
```

**Note:** Replace `YOUR_REGION` with your AWS region. Find region-specific ARNs in [Gremlin documentation](https://www.gremlin.com/docs/failure-flags-lambda).

### Set Environment Variables

```bash
aws lambda update-function-configuration \
  --function-name YOUR_FUNCTION_NAME \
  --region YOUR_REGION \
  --environment Variables="{
    AWS_LAMBDA_EXEC_WRAPPER=/opt/bootstrap,
    FAILURE_FLAGS_ENABLED=1,
    GREMLIN_LAMBDA_ENABLED=1,
    GREMLIN_CONFIG_ARN=arn:aws:ssm:YOUR_REGION:YOUR_ACCOUNT_ID:parameter/gremlin/config/YOUR_FUNCTION_NAME,
    GREMLIN_DEBUG=true
  }"
```

**Required Environment Variables:**
- `AWS_LAMBDA_EXEC_WRAPPER=/opt/bootstrap` - Activates Gremlin layer
- `FAILURE_FLAGS_ENABLED=1` - Enables Failure Flags functionality
- `GREMLIN_LAMBDA_ENABLED=1` - Enables Gremlin Lambda extension
- `GREMLIN_CONFIG_ARN` - Points to SSM parameter ARN
- `GREMLIN_DEBUG=true` - Enables debug logging (optional, recommended for setup)

---

## Step 5: Verify Setup

### Invoke Lambda Function

```bash
aws lambda invoke \
  --function-name YOUR_FUNCTION_NAME \
  --region YOUR_REGION \
  --payload '{"test": "gremlin"}' \
  /tmp/response.json
```

### Check CloudWatch Logs

```bash
aws logs tail /aws/lambda/YOUR_FUNCTION_NAME \
  --region YOUR_REGION \
  --since 5m \
  --follow
```

**Expected Success Indicators:**

```
[gremlin-lambda] Loading configuration file from ARN: arn:aws:ssm:...
[gremlin-lambda] [debug] Effective configuration file content: {"TeamID":"...","CertificateProvided":true,"PrivateKeyProvided":true,...}
[gremlin-lambda] Starting Gremlin Lambda [Version: v2.0.3, Debug: true]
[gremlin-lambda] [http-dependency-proxy] Starting
[gremlin-lambda] [https-dependency-proxy] Starting
[gremlin-lambda] Initializing the live version of the Lambda API Proxy on port :5033
[gremlin-lambda] Registered with Gremlin Data Plane API, roundtrip in XXms, agent ID: XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX
EXTENSION Name: gremlin-lambda State: Ready Events: [INVOKE, SHUTDOWN]
```

### Verify in Gremlin UI

1. Go to https://app.gremlin.com/services
2. Look for your Lambda function name
3. Verify labels match your configuration
4. Note the Agent ID

---

## Troubleshooting

### Issue: "configuration did not contain a team ID"

**Cause:** SSM parameter is empty or malformed

**Solution:**
```bash
# Check parameter content
aws ssm get-parameter \
  --name /gremlin/config/YOUR_FUNCTION_NAME \
  --region YOUR_REGION \
  --with-decryption

# If empty, recreate it
aws ssm put-parameter \
  --name /gremlin/config/YOUR_FUNCTION_NAME \
  --type SecureString \
  --tier Advanced \
  --value "$(cat config.yaml)" \
  --region YOUR_REGION \
  --overwrite
```

### Issue: "AccessDeniedException" when loading config

**Cause:** Lambda role lacks SSM permissions

**Solution:**
```bash
# Verify role has SSM policy attached
aws iam list-attached-role-policies \
  --role-name YOUR_LAMBDA_EXECUTION_ROLE

# If missing, attach the policy
aws iam attach-role-policy \
  --role-name YOUR_LAMBDA_EXECUTION_ROLE \
  --policy-arn arn:aws:iam::YOUR_ACCOUNT_ID:policy/GremlinConfigSSMAccess-YOUR_FUNCTION_NAME
```

### Issue: Service not appearing in Gremlin UI

**Causes:**
1. Lambda hasn't been invoked yet (service registers on first invocation)
2. Certificate/private key mismatch
3. Team ID incorrect

**Solution:**
1. Invoke the Lambda function at least once
2. Verify certificate and key are from the same team
3. Check CloudWatch logs for registration errors

### Issue: "Parameter value exceeds maximum size"

**Cause:** Using standard tier (4KB limit) instead of advanced tier

**Solution:**
```bash
# Delete and recreate with Advanced tier
aws ssm delete-parameter \
  --name /gremlin/config/YOUR_FUNCTION_NAME \
  --region YOUR_REGION

aws ssm put-parameter \
  --name /gremlin/config/YOUR_FUNCTION_NAME \
  --type SecureString \
  --tier Advanced \
  --value "$(cat config.yaml)" \
  --region YOUR_REGION
```

---

## Configuration Updates

### Updating Gremlin Configuration

One of the main benefits of Parameter Store is updating configuration without redeploying Lambda:

```bash
# Update the parameter
aws ssm put-parameter \
  --name /gremlin/config/YOUR_FUNCTION_NAME \
  --type SecureString \
  --tier Advanced \
  --value "$(cat updated-config.yaml)" \
  --region YOUR_REGION \
  --overwrite

# Lambda will load new config on next cold start
# To force reload, update Lambda environment (triggers restart)
aws lambda update-function-configuration \
  --function-name YOUR_FUNCTION_NAME \
  --region YOUR_REGION \
  --description "Force reload - $(date)"
```

---

## Terraform Example

For Infrastructure as Code deployments:

```hcl
# SSM Parameter (Note: Sensitive values should use separate secure method)
resource "aws_ssm_parameter" "gremlin_config" {
  name        = "/gremlin/config/${var.function_name}"
  description = "Gremlin Failure Flags configuration"
  type        = "SecureString"
  tier        = "Advanced"
  value       = file("${path.module}/config.yaml")
}

# IAM Policy for SSM Access
resource "aws_iam_policy" "gremlin_ssm" {
  name = "GremlinConfigSSMAccess-${var.function_name}"
  
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "GremlinConfigSSMAccess"
        Effect = "Allow"
        Action = [
          "ssm:GetParameter",
          "ssm:GetParameters"
        ]
        Resource = aws_ssm_parameter.gremlin_config.arn
      },
      {
        Sid    = "KMSDecryptForSSM"
        Effect = "Allow"
        Action = ["kms:Decrypt"]
        Resource = "*"
        Condition = {
          StringEquals = {
            "kms:ViaService" = "ssm.${var.region}.amazonaws.com"
          }
        }
      }
    ]
  })
}

# Attach policy to Lambda role
resource "aws_iam_role_policy_attachment" "gremlin_ssm" {
  role       = aws_iam_role.lambda_exec.name
  policy_arn = aws_iam_policy.gremlin_ssm.arn
}

# Lambda function configuration
resource "aws_lambda_function" "app" {
  function_name = var.function_name
  role          = aws_iam_role.lambda_exec.arn
  handler       = "index.handler"
  runtime       = "nodejs18.x"
  
  layers = [
    "arn:aws:lambda:${var.region}:044815399860:layer:gremlin-lambda-v2-x86_64:4"
  ]
  
  environment {
    variables = {
      AWS_LAMBDA_EXEC_WRAPPER = "/opt/bootstrap"
      FAILURE_FLAGS_ENABLED   = "1"
      GREMLIN_LAMBDA_ENABLED  = "1"
      GREMLIN_CONFIG_ARN      = aws_ssm_parameter.gremlin_config.arn
      GREMLIN_DEBUG           = "true"
    }
  }
}
```

---

## Best Practices

### Security

1. **Use Advanced Tier** for parameters >4KB (certificates require this)
2. **Enable encryption** with KMS (default for SecureString)
3. **Restrict IAM permissions** to specific parameter ARN
4. **Rotate credentials** by updating SSM parameter
5. **Never commit** config.yaml with real credentials to version control

### Configuration Management

1. **Use descriptive parameter names** (e.g., `/gremlin/config/production-api`)
2. **Tag parameters** for organization and cost tracking
3. **Version control** config.yaml template (without sensitive data)
4. **Document labels** used for targeting experiments
5. **Enable debug mode** initially, disable in production after validation

### Monitoring

1. **Check CloudWatch logs** for registration success
2. **Verify in Gremlin UI** that service appears
3. **Set up alerts** for Lambda errors
4. **Monitor costs** for Advanced tier parameters ($0.05/month each)

---

## Cost Considerations

| Component | Cost |
|-----------|------|
| SSM Parameter (Advanced) | $0.05/month per parameter |
| SSM API Calls | $0.05 per 10,000 calls (Lambda reads on cold start) |
| KMS Encryption | Included with SSM |
| Gremlin Layer | Free |
| Lambda Execution | Standard Lambda pricing |

**Typical monthly cost:** ~$0.10-0.50 depending on Lambda cold start frequency

---

## Additional Resources

- [Gremlin Failure Flags Documentation](https://www.gremlin.com/docs/failure-flags)
- [Gremlin Lambda Layer Documentation](https://www.gremlin.com/docs/failure-flags-lambda)
- [AWS Parameter Store Documentation](https://docs.aws.amazon.com/systems-manager/latest/userguide/systems-manager-parameter-store.html)
- [Gremlin Support](https://support.gremlin.com)

---

## Summary Checklist

- [ ] Download Gremlin team certificate and private key
- [ ] Create config.yaml with all required fields
- [ ] Store config in SSM Parameter Store (Advanced tier)
- [ ] Create IAM policy for SSM access
- [ ] Attach policy to Lambda execution role
- [ ] Add Gremlin layer to Lambda
- [ ] Set environment variables (especially GREMLIN_CONFIG_ARN)
- [ ] Invoke Lambda to trigger registration
- [ ] Verify in CloudWatch logs
- [ ] Confirm service appears in Gremlin UI
- [ ] Create and test failure flags

---

**Version:** 1.0  
**Last Updated:** 2025-10-03  
**Tested With:** Gremlin Lambda Layer v2.0.3, Node.js 18.x
