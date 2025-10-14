# GREMLIN_CONFIG_ARN and Health Checks Explained

## Question 1: How Does Gremlin Know to Look at GREMLIN_CONFIG_ARN?

### YES - It's a Built-in Default Environment Variable

The Gremlin Lambda Extension is **pre-programmed** to look for specific environment variables in a **priority order**.

### Environment Variable Priority (from Gremlin Lambda Extension):

The extension checks for configuration in this order:

**1. Direct Environment Variables (Highest Priority):**
```bash
GREMLIN_TEAM_ID=xxx
GREMLIN_TEAM_CERTIFICATE=xxx
GREMLIN_TEAM_PRIVATE_KEY=xxx
```

**2. Config File Path:**
```bash
GREMLIN_CONFIG_FILE=/var/task/config.yaml
```

**3. Config ARN (What We Use):**
```bash
GREMLIN_CONFIG_ARN=arn:aws:ssm:us-west-2:ACCOUNT:parameter/gremlin/config/NAME
```

**4. Config ARN with Role:**
```bash
GREMLIN_CONFIG_ARN=arn:aws:ssm:...
GREMLIN_CONFIG_ARN_ROLE=arn:aws:iam::ACCOUNT:role/NAME
```

### How the Extension Works:

```go
// Pseudocode of Gremlin Lambda Extension startup

func loadConfig() {
    // Check 1: Direct environment variables
    if os.Getenv("GREMLIN_TEAM_ID") != "" {
        config.TeamID = os.Getenv("GREMLIN_TEAM_ID")
        config.Certificate = os.Getenv("GREMLIN_TEAM_CERTIFICATE")
        config.PrivateKey = os.Getenv("GREMLIN_TEAM_PRIVATE_KEY")
        return config
    }
    
    // Check 2: Config file path
    if configFile := os.Getenv("GREMLIN_CONFIG_FILE"); configFile != "" {
        content := readFile(configFile)
        config = parseYAML(content)
        return config
    }
    
    // Check 3: Config ARN (SSM/Secrets Manager)
    if configARN := os.Getenv("GREMLIN_CONFIG_ARN"); configARN != "" {
        // Parse ARN to determine service (ssm or secretsmanager)
        if strings.Contains(configARN, "ssm") {
            content := callSSMGetParameter(configARN)
        } else if strings.Contains(configARN, "secretsmanager") {
            content := callSecretsManagerGetSecret(configARN)
        }
        config = parseYAML(content)
        return config
    }
    
    // No config found
    return error("No configuration provided")
}
```

### Supported ARN Formats:

**SSM Parameter Store (What We Use):**
```
arn:aws:ssm:REGION:ACCOUNT:parameter/PATH/TO/PARAMETER
```

**AWS Secrets Manager:**
```
arn:aws:secretsmanager:REGION:ACCOUNT:secret:SECRET_NAME
```

### Evidence from CloudWatch Logs:

When you look at your Lambda logs, you see:
```
[gremlin-lambda] [debug] GREMLIN_CONFIG_ARN=arn:aws:ssm:us-west-2:856940208208:parameter/gremlin/config/ff-v2-sean
[gremlin-lambda] Loading configuration file from ARN: arn:aws:ssm:...
```

This proves the extension **automatically recognizes and processes** `GREMLIN_CONFIG_ARN`.

### Documentation Reference:

From https://www.gremlin.com/docs/failure-flags-lambda:

> "Alternatively, you can load configuration files from AWS resources like secretsmanager secrets and ssm parameters:
> 1. FAILURE_FLAGS_ENABLED must be set to either true or yes or 1
> 2. GREMLIN_LAMBDA_ENABLED must be set to either true or yes or 1
> 3. **GREMLIN_CONFIG_ARN must be set to an ARN of a resource containing a Gremlin-Lambda configuration file**
> 4. GREMLIN_CONFIG_ROLE must be set to an ARN of a AWS IAM role to use when retrieving the configuration file"

**Answer:** `GREMLIN_CONFIG_ARN` is a **standard, built-in environment variable** that the Gremlin Lambda Extension is programmed to recognize and process automatically.

---

## Question 2: Health Checks for Lambda Failure Flags

### What Are Health Checks?

Health Checks monitor the state of your systems **before, during, and after** experiments to ensure they remain healthy. If a Health Check fails, Gremlin **automatically halts** the experiment.

### How Health Checks Work:

```
1. Experiment Starts
   ↓
2. Gremlin sends REST API request to your monitoring endpoint
   ↓
3. Checks response:
   - Response time (< threshold)
   - HTTP status code (200 OK)
   - JSON payload (specific values)
   ↓
4. If healthy: Continue experiment
   If unhealthy: HALT experiment immediately
   ↓
5. Repeat checks during experiment
   ↓
6. Final check after experiment ends
```

### Health Check Options for AWS Lambda:

---

#### Option 1: AWS CloudWatch Alarms (Recommended for Lambda)

**What to Monitor:**
- Lambda Errors
- Lambda Duration
- Lambda Throttles
- Lambda Concurrent Executions
- API Gateway 5xx Errors
- DynamoDB Throttles/Errors

**Setup:**

**Step 1: Create CloudWatch Alarm**
```bash
# Example: Lambda Error Rate Alarm
aws cloudwatch put-metric-alarm \
  --alarm-name ff-v2-lambda-error-rate \
  --alarm-description "Alert when Lambda error rate > 5%" \
  --metric-name Errors \
  --namespace AWS/Lambda \
  --statistic Average \
  --period 60 \
  --threshold 0.05 \
  --comparison-operator GreaterThanThreshold \
  --dimensions Name=FunctionName,Value=ff-v2-lambda-function-sean \
  --evaluation-periods 2 \
  --region us-west-2
```

**Step 2: Add to Gremlin as Health Check**
1. Go to https://app.gremlin.com/health-checks/list
2. Click **+ Health Check**
3. Select **AWS** from Observability Tool dropdown
4. Select your AWS Account ID
5. Enter name: "Lambda Error Rate"
6. Select **"Create from CloudWatch Alarm URL"**
7. Copy alarm URL from AWS Console
8. Paste into Gremlin
9. Click **Test Health Check**
10. Click **Create Health Check**

**Step 3: Associate with Experiment**
- When creating a Failure Flags experiment
- Select the Health Check from dropdown
- Gremlin will monitor it during the experiment

---

#### Option 2: Intelligent Health Checks (If Using ELB)

**Only works if:**
- Your Lambda is behind an Application Load Balancer (ALB)
- Service is mapped to the ELB in Gremlin

**Setup:**
1. Go to Service Settings in Gremlin
2. Navigate to Health Checks
3. Verify "Mapped ELB" field
4. Enable **"Use Intelligent Health Checks"**
5. Gremlin auto-creates Health Checks from ELB metrics

**Our Setup:**
- We use API Gateway (not ELB)
- So Intelligent Health Checks **won't work** for us
- Use CloudWatch alarms instead

---

#### Option 3: Custom HTTP Endpoint

**Create your own health endpoint:**

```javascript
// Add to index.js
exports.healthCheck = async (event) => {
  try {
    // Check DynamoDB connection
    await dynamodb.describeTable({ TableName: 'ff-v2-table-sean' }).promise();
    
    return {
      statusCode: 200,
      body: JSON.stringify({
        status: 'healthy',
        timestamp: Date.now()
      })
    };
  } catch (error) {
    return {
      statusCode: 500,
      body: JSON.stringify({
        status: 'unhealthy',
        error: error.message
      })
    };
  }
};
```

**Add API Gateway route:**
```
GET /health -> Lambda healthCheck function
```

**Add to Gremlin:**
1. Create Health Check
2. Select **Custom** endpoint
3. Enter URL: `https://k2ucl7rmx9.execute-api.us-west-2.amazonaws.com/poc/health`
4. Set success criteria:
   - HTTP Status Code: 200
   - Response timeout: 5000ms
   - JSON path: `$.status` equals `healthy`

---

#### Option 4: Third-Party Observability Tools

**Supported Integrations:**
- Datadog
- New Relic
- PagerDuty
- Prometheus
- Grafana
- Splunk
- Custom REST API

**Example with Datadog:**
1. Create Datadog monitor for Lambda metrics
2. Copy monitor URL
3. Add to Gremlin as Health Check
4. Gremlin queries Datadog API during experiments

---

### Recommended Health Checks for Our Lambda:

**1. Lambda Error Rate (Critical):**
```
Metric: AWS/Lambda Errors
Threshold: > 5% error rate
Period: 1 minute
Evaluation: 2 consecutive periods
```

**2. Lambda Duration (Performance):**
```
Metric: AWS/Lambda Duration
Threshold: > 3000ms (3 seconds)
Period: 1 minute
Evaluation: 2 consecutive periods
```

**3. API Gateway 5xx Errors:**
```
Metric: AWS/ApiGateway 5XXError
Threshold: > 10 errors
Period: 1 minute
Evaluation: 1 period
```

**4. DynamoDB Throttles:**
```
Metric: AWS/DynamoDB UserErrors
Threshold: > 0
Period: 1 minute
Evaluation: 1 period
```

---

### How to Set Up for Our Lambda:

**Step 1: Create CloudWatch Alarms**
```bash
# Lambda Errors
aws cloudwatch put-metric-alarm \
  --alarm-name ff-v2-lambda-errors \
  --metric-name Errors \
  --namespace AWS/Lambda \
  --statistic Sum \
  --period 60 \
  --threshold 5 \
  --comparison-operator GreaterThanThreshold \
  --dimensions Name=FunctionName,Value=ff-v2-lambda-function-sean \
  --evaluation-periods 2 \
  --region us-west-2

# Lambda Duration
aws cloudwatch put-metric-alarm \
  --alarm-name ff-v2-lambda-duration \
  --metric-name Duration \
  --namespace AWS/Lambda \
  --statistic Average \
  --period 60 \
  --threshold 3000 \
  --comparison-operator GreaterThanThreshold \
  --dimensions Name=FunctionName,Value=ff-v2-lambda-function-sean \
  --evaluation-periods 2 \
  --region us-west-2
```

**Step 2: Get Alarm URLs**
```bash
# Get alarm ARN
aws cloudwatch describe-alarms \
  --alarm-names ff-v2-lambda-errors \
  --region us-west-2 \
  --query 'MetricAlarms[0].AlarmArn'

# Construct URL
https://console.aws.amazon.com/cloudwatch/home?region=us-west-2#alarmsV2:alarm/ff-v2-lambda-errors
```

**Step 3: Add to Gremlin**
1. Go to https://app.gremlin.com/health-checks/list
2. Click **+ Health Check**
3. Select **AWS**
4. Authenticate with your AWS account
5. Paste alarm URL
6. Test and create

**Step 4: Use in Experiments**
- When creating Failure Flags experiment
- Select Health Check: "ff-v2-lambda-errors"
- Gremlin monitors during experiment
- Auto-halts if alarm triggers

---

### What Happens During an Experiment:

```
1. Experiment starts: "Lambda_latency"
   ↓
2. Gremlin checks Health Check (CloudWatch alarm)
   - Alarm state: OK ✅
   ↓
3. Experiment runs (injecting 1000ms latency)
   ↓
4. Gremlin checks Health Check every 30 seconds
   - Alarm state: OK ✅
   ↓
5. If Lambda error rate > 5%:
   - Alarm state: ALARM ❌
   - Gremlin HALTS experiment immediately
   - Removes latency injection
   - Lambda returns to normal
   ↓
6. Experiment ends normally or halted
   ↓
7. Final Health Check
   - Alarm state: OK ✅
```

---

## Summary

### Question 1: How does Gremlin know about GREMLIN_CONFIG_ARN?

**Answer:** It's a **built-in, pre-programmed environment variable** that the Gremlin Lambda Extension automatically recognizes and processes. The extension checks for it in a specific priority order:
1. Direct env vars (GREMLIN_TEAM_ID, etc.)
2. GREMLIN_CONFIG_FILE
3. **GREMLIN_CONFIG_ARN** ← We use this
4. GREMLIN_CONFIG_ARN + GREMLIN_CONFIG_ARN_ROLE

### Question 2: What Health Check should I use for Lambda?

**Answer:** Use **AWS CloudWatch Alarms** - they're:
- ✅ Already integrated with Lambda metrics
- ✅ No additional infrastructure needed
- ✅ Native Gremlin support
- ✅ Automatic monitoring during experiments

**Recommended Setup:**
1. Create CloudWatch alarms for Lambda errors and duration
2. Add alarms to Gremlin as Health Checks
3. Associate Health Checks with Failure Flags experiments
4. Gremlin auto-halts experiments if alarms trigger

**NOT automatic** - you must manually:
1. Create the CloudWatch alarms
2. Add them to Gremlin
3. Associate with experiments

But once configured, monitoring is automatic during experiments!

---

## Documentation Links

**Config ARN:**
- https://www.gremlin.com/docs/failure-flags-lambda#setting-required-environment-variables

**Health Checks:**
- Overview: https://www.gremlin.com/docs/platform-health-checks
- CloudWatch: https://www.gremlin.com/docs/platform-health-checks-amazon-cloudwatch
- Create: https://app.gremlin.com/health-checks/list
