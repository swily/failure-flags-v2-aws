# AWS Parameter Store Troubleshooting Guide for Gremlin Lambda

## Understanding the Error

**Error Message:**
```
[gremlin-lambda] Loading configuration file from ARN: "arn:aws:ssm:us-west-2:226324427081:parameter/gremlin/config"
Effective Configuration: { TeamID: [EMPTY], CertificateProvided: false, PrivateKeyProvided: false }
Multiple configuration validation errors:
- configuration did not contain a team ID
- configuration did not contain a certificate  
- configuration did not contain a private key
```

**What This Means:**
The Gremlin Lambda layer successfully called the SSM API but received an empty or invalid configuration.

---

## How Parameter Store Works with Gremlin Lambda

### The Complete Flow

```
1. Lambda Cold Start
   ↓
2. Gremlin Layer Extension Loads
   ↓
3. Layer Reads Environment Variable: GREMLIN_CONFIG_ARN
   ↓
4. Layer Calls AWS SSM API: GetParameter
   ↓
5. IAM Checks Permissions (ssm:GetParameter)
   ↓
6. SSM Returns Encrypted Parameter Value
   ↓
7. KMS Decrypts the Value
   ↓
8. Layer Receives Plain Text YAML/JSON
   ↓
9. Layer Parses Configuration
   ↓
10. Layer Validates Required Fields:
    - team_id (REQUIRED)
    - team_certificate (REQUIRED)
    - team_private_key (REQUIRED)
   ↓
11. If Valid: Register with Gremlin API
    If Invalid: Show error message
```

---

## Diagnostic Steps (In Order)

### Step 1: Verify Parameter Exists

```bash
# Check if parameter exists
aws ssm describe-parameters \
  --parameter-filters "Key=Name,Values=/gremlin/config" \
  --region us-west-2

# Expected output if exists:
{
  "Parameters": [
    {
      "Name": "/gremlin/config",
      "Type": "SecureString",
      "LastModifiedDate": "...",
      "Version": 1
    }
  ]
}

# If output is empty: Parameter doesn't exist
```

**If Parameter Doesn't Exist:**
```bash
# Create it with proper config
aws ssm put-parameter \
  --name /gremlin/config \
  --type SecureString \
  --tier Advanced \
  --value "$(cat config.yaml)" \
  --region us-west-2
```

---

### Step 2: Check Parameter Value

```bash
# Get parameter value (decrypted)
aws ssm get-parameter \
  --name /gremlin/config \
  --region us-west-2 \
  --with-decryption \
  --query 'Parameter.Value' \
  --output text
```

**What to Look For:**

✅ **Good Response:**
```yaml
debug: true
trace: true
lambda_proxy_enabled: true
lambda_proxy_port: :5033
dependency_proxy_enabled: true
dependency_proxy_port: localhost:5034
labels:
    env: production
    project: my-project
team_id: YOUR_TEAM_ID_HERE
team_certificate: |
  -----BEGIN CERTIFICATE-----
  MIIBxxx...
  -----END CERTIFICATE-----
team_private_key: |
  -----BEGIN EC PRIVATE KEY-----
  MHcCAQEEI...
  -----END EC PRIVATE KEY-----
```

❌ **Bad Responses:**

**Empty String:**
```
""
```
**Fix:** Parameter exists but has no value - recreate it

**Missing Required Fields:**
```yaml
debug: true
# Missing team_id, certificate, private_key
```
**Fix:** Add missing fields

**Wrong Format (JSON instead of YAML):**
```json
{"team_id": "..."}
```
**Fix:** Gremlin layer expects YAML format

---

### Step 3: Verify IAM Permissions

```bash
# Get Lambda's execution role
aws lambda get-function \
  --function-name YOUR_FUNCTION_NAME \
  --region us-west-2 \
  --query 'Configuration.Role' \
  --output text

# Example output:
# arn:aws:iam::226324427081:role/lambda-execution-role

# Extract role name
ROLE_NAME="lambda-execution-role"

# List attached policies
aws iam list-attached-role-policies \
  --role-name $ROLE_NAME
```

**Required Policy:**
```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": [
        "ssm:GetParameter",
        "ssm:GetParameters"
      ],
      "Resource": "arn:aws:ssm:us-west-2:226324427081:parameter/gremlin/config"
    },
    {
      "Effect": "Allow",
      "Action": ["kms:Decrypt"],
      "Resource": "*",
      "Condition": {
        "StringEquals": {
          "kms:ViaService": "ssm.us-west-2.amazonaws.com"
        }
      }
    }
  ]
}
```

**If Missing:**
```bash
# Create policy file
cat > /tmp/ssm-policy.json << 'EOF'
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": ["ssm:GetParameter"],
      "Resource": "arn:aws:ssm:us-west-2:226324427081:parameter/gremlin/config"
    },
    {
      "Effect": "Allow",
      "Action": ["kms:Decrypt"],
      "Resource": "*",
      "Condition": {
        "StringEquals": {
          "kms:ViaService": "ssm.us-west-2.amazonaws.com"
        }
      }
    }
  ]
}
EOF

# Create policy
aws iam create-policy \
  --policy-name GremlinConfigSSMAccess \
  --policy-document file:///tmp/ssm-policy.json

# Attach to role
aws iam attach-role-policy \
  --role-name $ROLE_NAME \
  --policy-arn arn:aws:iam::226324427081:policy/GremlinConfigSSMAccess
```

---

### Step 4: Verify Environment Variable

```bash
# Check Lambda environment variables
aws lambda get-function-configuration \
  --function-name YOUR_FUNCTION_NAME \
  --region us-west-2 \
  --query 'Environment.Variables'
```

**Required:**
```json
{
  "AWS_LAMBDA_EXEC_WRAPPER": "/opt/bootstrap",
  "FAILURE_FLAGS_ENABLED": "1",
  "GREMLIN_LAMBDA_ENABLED": "1",
  "GREMLIN_CONFIG_ARN": "arn:aws:ssm:us-west-2:226324427081:parameter/gremlin/config",
  "GREMLIN_DEBUG": "true"
}
```

**Common Mistakes:**
- ❌ `GREMLIN_CONFIG_FILE` instead of `GREMLIN_CONFIG_ARN`
- ❌ Wrong parameter name in ARN
- ❌ Wrong region in ARN
- ❌ Missing `GREMLIN_LAMBDA_ENABLED`

**Fix:**
```bash
aws lambda update-function-configuration \
  --function-name YOUR_FUNCTION_NAME \
  --region us-west-2 \
  --environment Variables="{
    AWS_LAMBDA_EXEC_WRAPPER=/opt/bootstrap,
    FAILURE_FLAGS_ENABLED=1,
    GREMLIN_LAMBDA_ENABLED=1,
    GREMLIN_CONFIG_ARN=arn:aws:ssm:us-west-2:226324427081:parameter/gremlin/config,
    GREMLIN_DEBUG=true
  }"
```

---

## How to Store Configuration Correctly

### Method 1: From File (Recommended)

```bash
# 1. Create config.yaml with all required fields
cat > config.yaml << 'EOF'
debug: true
trace: true
lambda_proxy_enabled: true
lambda_proxy_port: :5033
dependency_proxy_enabled: true
dependency_proxy_port: localhost:5034
labels:
    env: production
    project: my-lambda
team_id: YOUR_TEAM_ID_HERE
team_certificate: |
  -----BEGIN CERTIFICATE-----
  PASTE_YOUR_CERTIFICATE_HERE
  -----END CERTIFICATE-----
team_private_key: |
  -----BEGIN EC PRIVATE KEY-----
  PASTE_YOUR_PRIVATE_KEY_HERE
  -----END EC PRIVATE KEY-----
EOF

# 2. Store in Parameter Store
aws ssm put-parameter \
  --name /gremlin/config \
  --type SecureString \
  --tier Advanced \
  --value "$(cat config.yaml)" \
  --region us-west-2 \
  --overwrite

# 3. Verify it was stored correctly
aws ssm get-parameter \
  --name /gremlin/config \
  --region us-west-2 \
  --with-decryption \
  --query 'Parameter.Value' \
  --output text | head -20
```

### Method 2: Direct Input

```bash
# Store directly (escape quotes properly)
aws ssm put-parameter \
  --name /gremlin/config \
  --type SecureString \
  --tier Advanced \
  --value 'debug: true
trace: true
lambda_proxy_enabled: true
lambda_proxy_port: :5033
dependency_proxy_enabled: true
dependency_proxy_port: localhost:5034
labels:
    env: production
team_id: YOUR_TEAM_ID
team_certificate: |
  -----BEGIN CERTIFICATE-----
  YOUR_CERT_HERE
  -----END CERTIFICATE-----
team_private_key: |
  -----BEGIN EC PRIVATE KEY-----
  YOUR_KEY_HERE
  -----END EC PRIVATE KEY-----' \
  --region us-west-2 \
  --overwrite
```

---

## How Gremlin Layer Retrieves Configuration

### Behind the Scenes

The Gremlin Lambda layer (v2.0.3) does this automatically:

```go
// Pseudocode of what Gremlin layer does

1. Read environment variable GREMLIN_CONFIG_ARN
   configARN := os.Getenv("GREMLIN_CONFIG_ARN")
   
2. Parse ARN to extract parameter name
   parameterName := "/gremlin/config"
   region := "us-west-2"
   
3. Call AWS SSM API
   ssmClient := ssm.New(session.New(&aws.Config{Region: region}))
   result, err := ssmClient.GetParameter(&ssm.GetParameterInput{
       Name:           &parameterName,
       WithDecryption: aws.Bool(true),
   })
   
4. Get decrypted value
   configYAML := *result.Parameter.Value
   
5. Parse YAML
   var config GremlinConfig
   yaml.Unmarshal([]byte(configYAML), &config)
   
6. Validate required fields
   if config.TeamID == "" {
       return error("configuration did not contain a team ID")
   }
   if config.Certificate == "" {
       return error("configuration did not contain a certificate")
   }
   if config.PrivateKey == "" {
       return error("configuration did not contain a private key")
   }
   
7. Register with Gremlin API
   registerService(config)
```

**Key Points:**
- Layer uses AWS SDK automatically (uses Lambda's execution role)
- Decryption happens automatically (`WithDecryption: true`)
- No custom code needed in your Lambda function
- All handled by the Gremlin layer extension

---

## Common Issues and Solutions

### Issue 1: "Parameter value exceeds maximum size"

**Error:**
```
ValidationException: Standard tier parameters support a maximum parameter value of 4096 characters
```

**Cause:** Using standard tier (4KB limit)

**Solution:**
```bash
aws ssm put-parameter \
  --name /gremlin/config \
  --type SecureString \
  --tier Advanced \  # ← Add this
  --value "$(cat config.yaml)" \
  --region us-west-2
```

**Cost:** $0.05/month for Advanced tier

---

### Issue 2: Empty Configuration Returned

**Symptoms:**
```
Effective Configuration: { TeamID: [EMPTY], CertificateProvided: false }
```

**Diagnosis:**
```bash
# Check parameter value
aws ssm get-parameter \
  --name /gremlin/config \
  --region us-west-2 \
  --with-decryption

# If Value is empty string or null:
{
  "Parameter": {
    "Value": ""  # ← Problem
  }
}
```

**Solution:**
```bash
# Recreate with actual content
aws ssm put-parameter \
  --name /gremlin/config \
  --type SecureString \
  --tier Advanced \
  --value "$(cat config.yaml)" \
  --region us-west-2 \
  --overwrite
```

---

### Issue 3: Wrong Format

**Symptoms:**
```
[gremlin-lambda] Failed to parse configuration
```

**Cause:** JSON instead of YAML, or invalid YAML syntax

**Solution:**
```bash
# Validate YAML locally first
python3 -c "import yaml; yaml.safe_load(open('config.yaml'))"

# If valid, store it
aws ssm put-parameter \
  --name /gremlin/config \
  --type SecureString \
  --tier Advanced \
  --value "$(cat config.yaml)" \
  --region us-west-2 \
  --overwrite
```

---

### Issue 4: IAM Permission Denied

**Symptoms in CloudWatch:**
```
[gremlin-lambda] AccessDeniedException: User is not authorized to perform: ssm:GetParameter
```

**Solution:**
```bash
# Add SSM policy to Lambda role
aws iam attach-role-policy \
  --role-name YOUR_LAMBDA_ROLE \
  --policy-arn arn:aws:iam::aws:policy/AmazonSSMReadOnlyAccess

# Or create custom policy (more secure)
# See Step 3 above
```

---

## Complete Working Example

### 1. Download Gremlin Credentials

From https://app.gremlin.com/settings/teams:
- Team ID
- Certificate (download .crt file)
- Private Key (download .key file)

### 2. Create Configuration File

```bash
cat > config.yaml << EOF
debug: true
trace: true
lambda_proxy_enabled: true
lambda_proxy_port: :5033
dependency_proxy_enabled: true
dependency_proxy_port: localhost:5034
labels:
    env: production
    project: my-lambda
    region: us-west-2
team_id: $(cat team_id.txt)
team_certificate: |
$(cat gremlin.crt | sed 's/^/  /')
team_private_key: |
$(cat gremlin.key | sed 's/^/  /')
EOF
```

### 3. Store in Parameter Store

```bash
aws ssm put-parameter \
  --name /gremlin/config \
  --type SecureString \
  --tier Advanced \
  --value "$(cat config.yaml)" \
  --region us-west-2 \
  --description "Gremlin Failure Flags configuration" \
  --overwrite
```

### 4. Verify Storage

```bash
# Check it exists
aws ssm describe-parameters \
  --parameter-filters "Key=Name,Values=/gremlin/config" \
  --region us-west-2

# Check content (first 500 chars)
aws ssm get-parameter \
  --name /gremlin/config \
  --region us-west-2 \
  --with-decryption \
  --query 'Parameter.Value' \
  --output text | head -c 500
```

### 5. Configure Lambda

```bash
# Update environment variable
aws lambda update-function-configuration \
  --function-name my-lambda \
  --region us-west-2 \
  --environment Variables="{
    AWS_LAMBDA_EXEC_WRAPPER=/opt/bootstrap,
    FAILURE_FLAGS_ENABLED=1,
    GREMLIN_LAMBDA_ENABLED=1,
    GREMLIN_CONFIG_ARN=arn:aws:ssm:us-west-2:ACCOUNT_ID:parameter/gremlin/config,
    GREMLIN_DEBUG=true
  }"
```

### 6. Test

```bash
# Invoke Lambda
aws lambda invoke \
  --function-name my-lambda \
  --region us-west-2 \
  --payload '{}' \
  /tmp/response.json

# Check logs
aws logs tail /aws/lambda/my-lambda \
  --region us-west-2 \
  --since 2m \
  --follow
```

**Expected Success:**
```
[gremlin-lambda] Loading configuration file from ARN: arn:aws:ssm:...
[gremlin-lambda] Registered with Gremlin Data Plane API, agent ID: XXXXXXXX
```

---

## Summary

**How Parameter Store Works:**
1. ✅ Store YAML config in SSM Parameter (Advanced tier)
2. ✅ Lambda role has ssm:GetParameter permission
3. ✅ Environment variable GREMLIN_CONFIG_ARN points to parameter
4. ✅ Gremlin layer automatically retrieves and parses config
5. ✅ Service registers with Gremlin

**Most Common Issue:**
- Parameter exists but is **empty** or **missing required fields**

**Quick Fix:**
```bash
aws ssm put-parameter \
  --name /gremlin/config \
  --type SecureString \
  --tier Advanced \
  --value "$(cat config.yaml)" \
  --region us-west-2 \
  --overwrite
```

**Verification:**
```bash
aws ssm get-parameter \
  --name /gremlin/config \
  --region us-west-2 \
  --with-decryption | jq -r '.Parameter.Value' | grep team_id
```

Should output: `team_id: YOUR_TEAM_ID`
