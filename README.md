# Gremlin Failure Flags v2 - AWS Lambda with Parameter Store

Production-ready example of deploying Gremlin Failure Flags v2 in AWS Lambda using AWS Systems Manager Parameter Store for secure configuration management.

##  What This Demonstrates

-  Secure credential storage using AWS SSM Parameter Store (Advanced tier)
-  Automatic service registration with Gremlin
-  Configuration updates without Lambda redeployment
-  Complete IAM permission setup
-  Terraform infrastructure as code

##  Prerequisites

- AWS Account with Lambda and SSM access
- Gremlin account ([sign up free](https://app.gremlin.com/signup))
- Terraform or OpenTofu installed
- AWS CLI configured
- Node.js 18.x (for local testing)

##  Quick Start

### Step 1: Download Gremlin Credentials

1. Go to https://app.gremlin.com/settings/teams
2. Download your team certificate and private key
3. Note your Team ID

### Step 2: Create Configuration File

```bash
# Copy the example config
cp config.example.yaml config.yaml

# Edit config.yaml and add your credentials:
# - team_id: YOUR_TEAM_ID
# - team_certificate: (paste certificate content)
# - team_private_key: (paste private key content)
```

**Important:** `config.yaml` is gitignored and will not be committed.

### Step 3: Store Config in AWS Parameter Store

```bash
# Store configuration in SSM Parameter Store (Advanced tier required for >4KB)
aws ssm put-parameter \
  --name /gremlin/config/ff-v2-YOUR_NAME \
  --type SecureString \
  --tier Advanced \
  --value "$(cat config.yaml)" \
  --region us-west-2 \
  --description "Gremlin Failure Flags configuration"

# Verify it was stored
aws ssm get-parameter \
  --name /gremlin/config/ff-v2-YOUR_NAME \
  --region us-west-2 \
  --with-decryption \
  --query 'Parameter.Value' \
  --output text | head -20
```

### Step 4: Configure Terraform

```bash
# Create terraform.tfvars with your name suffix
echo 'name_suffix = "your-name"' > terraform.tfvars
```

### Step 5: Update main.tf for SSM

Edit `main.tf` line 72 to use SSM Parameter Store:

```hcl
environment {
  variables = {
    AWS_LAMBDA_EXEC_WRAPPER = "/opt/bootstrap"
    FAILURE_FLAGS_ENABLED   = "1"
    GREMLIN_LAMBDA_ENABLED  = "1"
    # Change this line:
    GREMLIN_CONFIG_ARN      = "arn:aws:ssm:us-west-2:YOUR_ACCOUNT_ID:parameter/gremlin/config/ff-v2-YOUR_NAME"
    GREMLIN_DEBUG           = "true"
    TABLE_NAME              = aws_dynamodb_table.ff_table.name
  }
}
```

**Note:** Replace `YOUR_ACCOUNT_ID` with your AWS account ID and `YOUR_NAME` with your name suffix.

### Step 6: Add IAM Policy for SSM Access

Add this to `main.tf` after line 44:

```hcl
# SSM Parameter Store access for Gremlin config
resource "aws_iam_policy" "ssm_policy" {
  name = "gremlin-config-ssm-access-ff-v2-${var.name_suffix}"
  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Sid    = "GremlinConfigSSMAccess",
        Effect = "Allow",
        Action = [
          "ssm:GetParameter",
          "ssm:GetParameters"
        ],
        Resource = "arn:aws:ssm:us-west-2:*:parameter/gremlin/config/ff-v2-${var.name_suffix}"
      },
      {
        Sid    = "KMSDecryptForSSM",
        Effect = "Allow",
        Action = ["kms:Decrypt"],
        Resource = "*",
        Condition = {
          StringEquals = {
            "kms:ViaService" = "ssm.us-west-2.amazonaws.com"
          }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "lambda_ssm_attach" {
  role       = aws_iam_role.lambda_exec.name
  policy_arn = aws_iam_policy.ssm_policy.arn
}
```

### Step 7: Deploy Infrastructure

```bash
# Initialize Terraform
terraform init

# Review the plan
terraform plan

# Deploy
terraform apply
```

### Step 8: Test the Lambda

```bash
# Get the API Gateway URL
export APIGW_INVOKE_URL=$(terraform output -raw invoke_url)

# Test POST endpoint
curl -X POST \
  -H "Content-Type: application/json" \
  -d '{"message": "testing SSM Parameter Store config"}' \
  $APIGW_INVOKE_URL/message

# Check CloudWatch logs
aws logs tail /aws/lambda/ff-v2-lambda-function-YOUR_NAME \
  --region us-west-2 \
  --follow
```

### Step 9: Verify in Gremlin UI

1. Go to https://app.gremlin.com/services
2. Look for your Lambda function
3. Verify labels match your configuration
4. Note the Agent ID

**Expected CloudWatch Logs:**
```
[gremlin-lambda] Loading configuration file from ARN: arn:aws:ssm:...
[gremlin-lambda] Registered with Gremlin Data Plane API, agent ID: XXXXXXXX
EXTENSION Name: gremlin-lambda State: Ready
```

## �� Configuration

### Required Environment Variables

```bash
AWS_LAMBDA_EXEC_WRAPPER=/opt/bootstrap
FAILURE_FLAGS_ENABLED=1
GREMLIN_LAMBDA_ENABLED=1
GREMLIN_CONFIG_ARN=arn:aws:ssm:REGION:ACCOUNT:parameter/gremlin/config/NAME
GREMLIN_DEBUG=true
```

### config.yaml Structure

```yaml
debug: true
trace: true
lambda_proxy_enabled: true
lambda_proxy_port: :5033
dependency_proxy_enabled: true
dependency_proxy_port: localhost:5034
labels:
    env: production
    project: your-project
    region: us-west-2
team_id: YOUR_TEAM_ID
team_certificate: |
  -----BEGIN CERTIFICATE-----
  ...
  -----END CERTIFICATE-----
team_private_key: |
  -----BEGIN EC PRIVATE KEY-----
  ...
  -----END EC PRIVATE KEY-----
```

##  Troubleshooting

### Service Not Registering

**Check CloudWatch logs for:**
```
[gremlin-lambda] Loading configuration file from ARN: ...
[gremlin-lambda] Registered with Gremlin Data Plane API
```

**Common issues:**
1. SSM parameter empty or doesn't exist
2. Missing IAM permissions (ssm:GetParameter)
3. Wrong parameter ARN in environment variable
4. Certificate/key mismatch

**Quick fix:**
```bash
# Verify parameter exists and has content
aws ssm get-parameter \
  --name /gremlin/config/ff-v2-YOUR_NAME \
  --region us-west-2 \
  --with-decryption

# If empty, recreate it
aws ssm put-parameter \
  --name /gremlin/config/ff-v2-YOUR_NAME \
  --type SecureString \
  --tier Advanced \
  --value "$(cat config.yaml)" \
  --region us-west-2 \
  --overwrite
```

### "Parameter value exceeds maximum size"

Use Advanced tier (supports up to 8KB):
```bash
aws ssm put-parameter \
  --name /gremlin/config/ff-v2-YOUR_NAME \
  --type SecureString \
  --tier Advanced \  # ← Required for configs with certificates
  --value "$(cat config.yaml)" \
  --region us-west-2
```

##  Cost

| Component | Monthly Cost |
|-----------|--------------|
| SSM Parameter (Advanced) | $0.05 |
| SSM API Calls | ~$0.01 |
| Lambda Execution | Standard pricing |
| **Total** | **~$0.10-0.50** |

##  Security

- ⚠️ **Never commit `config.yaml` with real credentials**
-  SSM parameters are encrypted with KMS
-  IAM policies restrict access to specific parameters
-  Rotate credentials by updating SSM parameter

##  Resources

- [Gremlin Failure Flags Documentation](https://www.gremlin.com/docs/failure-flags)
- [Gremlin Lambda Layer](https://www.gremlin.com/docs/failure-flags-lambda)
- [AWS Parameter Store](https://docs.aws.amazon.com/systems-manager/latest/userguide/systems-manager-parameter-store.html)

##  Contributing

This is a reference implementation. For production use:
1. Review security settings
2. Adjust IAM permissions to your needs
3. Configure appropriate labels for targeting
4. Set up monitoring and alerting

##  License

This example is provided as-is for demonstration purposes.
