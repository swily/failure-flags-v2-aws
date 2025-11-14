# ECS Failure Flags Deployment Verification Guide for AWS UI

---

## Step 1: Verify Task Definition Configuration

### Open Task Definition
1. From your service page, click the **Task definition** link (e.g., `your-task:3`)
2. Or: ECS → Task Definitions → Your task family → Latest revision

### Download the JSON
1. Click the **JSON** tab at the top
2. Click **Download JSON** button
3. Save the file as `task-definition.json`
4. Open it in a text editor

### Find the Sidecar Container
Search for: `"name": "failure-flags-sidecar"` or `"name": "gremlin-sidecar"`

### Verify Sidecar Environment Variables

**Should have these 4 variables:**

```json
"environment": [
  {
    "name": "GREMLIN_SIDECAR_ENABLED",
    "value": "true"
  },
  {
    "name": "GREMLIN_CONFIG_ARN",
    "value": "arn:aws:ssm:REGION:ACCOUNT:parameter/YOUR_PATH"
  },
  {
    "name": "GREMLIN_DEBUG",
    "value": "true"
  },
  {
    "name": "GREMLIN_TRACE",
    "value": "true"
  }
]
```

**Should NOT have these variables:**
- `GREMLIN_TEAM_CERTIFICATE`
- `GREMLIN_TEAM_PRIVATE_KEY`
- `GREMLIN_TEAM_ID`
- `GREMLIN_DEPENDENCY_PROXY_ENABLED`
- `GREMLIN_DEPENDENCY_PROXY_PORT`

### Find the App Container
Search for: `"name": "app"` (or your application container name)

### Verify App Environment Variables

**Must have these proxy settings:**

```json
"environment": [
  {
    "name": "HTTP_PROXY",
    "value": "http://localhost:5034"
  },
  {
    "name": "HTTPS_PROXY",
    "value": "http://localhost:5034"
  }
]
```

### Verify IAM Roles

In the JSON, find these near the top:

```json
"taskRoleArn": "arn:aws:iam::ACCOUNT:role/YOUR_TASK_ROLE",
"executionRoleArn": "arn:aws:iam::ACCOUNT:role/YOUR_EXECUTION_ROLE"
```

**Copy the task role name** (the part after `/role/`) - you'll need it in Step 3.

**Success:** Task definition has correct configuration

---

## Step 3: Verify IAM Permissions (Task Role)

### Navigate to IAM
1. Open AWS Console
2. Search for **IAM** in the top search bar
3. Click **IAM**

### Find Your Task Role
1. Click **Roles** in the left sidebar
2. In the search box, paste your **task role name** from Step 2
3. Click the role name

### Check Attached Policies
1. Click the **Permissions** tab
2. Look for a policy with "ssm" or "parameter" in the name
   - Example: `ff-ecs-ssm-parameter-access-dependency-only`

### Verify SSM Policy Permissions
1. Click the policy name
2. Click **{} JSON** tab
3. Verify it contains:

**Required permissions:**
```json
{
  "Action": [
    "ssm:GetParameter",
    "ssm:GetParameters"
  ],
  "Resource": "arn:aws:ssm:REGION:ACCOUNT:parameter/YOUR_PARAMETER_PATH"
}
```

**AND:**
```json
{
  "Action": ["kms:Decrypt"],
  "Resource": "*"
}
```

** Success:** Task role has SSM permissions

---

## Step 4: Verify Parameter Store Configuration

### Navigate to Systems Manager
1. Open AWS Console
2. Search for **Systems Manager** in the top search bar
3. Click **Systems Manager**

### Find Your Parameter
1. Click **Parameter Store** in the left sidebar
2. Search for your parameter name (from `GREMLIN_CONFIG_ARN`)
   - Example: `/gremlin/config`
3. Click the parameter name

### Check Parameter Details
1. Verify:
   - **Type:** SecureString
   - **KMS key:** Default or custom
2. Click **Show** under Value to decrypt

### Verify Parameter Content

**contains these fields:**

```yaml
team_id: YOUR_TEAM_ID

team_certificate: |
  -----BEGIN CERTIFICATE-----
  ...
  -----END CERTIFICATE-----

team_private_key: |
  -----BEGIN EC PRIVATE KEY-----
  ...
  -----END EC PRIVATE KEY-----

dependency_proxy_enabled: true
dependency_proxy_port: localhost:5034

ingress_proxy_enabled: false
```

---

## Step 5: Verify Sidecar Startup Logs

### Navigate to CloudWatch Logs
1. Open AWS Console
2. Search for **CloudWatch** in the top search bar
3. Click **CloudWatch**

### Find Sidecar Log Group
1. Click **Log groups** in the left sidebar
2. Search for your sidecar log group
   - Example: `/ecs/failure-flags-sidecar-dependency-only`
   - Example: `/ecs/gremlin-sidecar`
3. Click the log group name

### Find Latest Log Stream
1. Click **Search log group** at the top
2. In the time picker, select **Last 1 hour**
3. Sort by **Last event time** (descending)
4. Click the **most recent log stream**

### Look for Configuration Loading

**Search for:** `Loading configuration`

**Expected log line:**
```
[failure-flags-sidecar] Loading configuration file from ARN: arn:aws:ssm:REGION:ACCOUNT:parameter/YOUR_PATH
```


### Look for Gremlin Registration

**Search for:** `Registered`

**Expected log line:**
```
[failure-flags-sidecar] Registered with Gremlin Data Plane API, roundtrip in XXms, agent ID: XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX
```

**Success indicator:** You see an agent ID (UUID format)


### Look for Effective Configuration

**Search for:** `Effective configuration`

**Expected log output:**
```json
{
  "TeamID":"YOUR_TEAM_ID",
  "Certificate":"redacted value (XXX characters)",
  "PrivateKey":"redacted value (XXX characters)",
  "HTTPConnectProxyEnabled":true,
  "HTTPConnectProxyPort":"localhost:5034"
}
```

**Verify:**
- `TeamID` matches your Gremlin team
- `Certificate` and `PrivateKey` show as "redacted" (security working!)
- `HTTPConnectProxyEnabled: true`
- `HTTPConnectProxyPort: "localhost:5034"`

**Success:** Sidecar loaded config and registered with Gremlin

---

## Step 6: Verify App Container Logs

### Find App Log Group
1. In CloudWatch → Log groups
2. Search for your app log group
   - Example: `/ecs/ff-app-dependency-only`
   - Example: `/ecs/your-app-name`
3. Click the log group name

### Find Latest Log Stream
1. Sort by **Last event time** (descending)
2. Click the most recent log stream

### Look for Proxy Configuration

**Search for:** `proxy` or `PROXY`

**Expected log lines:**
```
Configuring AWS SDK with proxy...
HTTPS_PROXY: http://localhost:5034
HTTP_PROXY: http://localhost:5034
```

**Success:** App is configured to route traffic through sidecar

---

## Step 7: Verify Traffic Interception

Generate Test Traffic to your app and then:

### Check Sidecar Logs for Interception

1. Go back to CloudWatch → Sidecar log group
2. Refresh the latest log stream
3. **Search for:** `tunnel` or `Establishing`

**Expected log lines:**
```
[https-dependency-proxy] [debug] Establishing tunnel to dynamodb.REGION.amazonaws.com:443
[https-dependency-proxy] [debug] Tunnel established: 127.0.0.1:XXXXX <-> dynamodb.REGION.amazonaws.com:443
```

**Success:** Sidecar is intercepting dependency calls

---

## Step 8: Verify Failure Flags in Gremlin UI

### Login to Gremlin
1. Go to: https://app.gremlin.com

### Check Services
1. Click **Failure Flags** in the left sidebar
2. Click **Services**
3. Look for your service name
   - Usually matches your ECS service name or task family



### Check Failure Flags
1. Click **Failure Flags** in the left sidebar
2. Click **Flags**
3. You should see flags like:
   - `dependency-dynamodb.REGION.amazonaws.com` (if using DynamoDB)
   - `dependency-HOSTNAME` (for other dependencies)
   - `http-ingress` (if ingress proxy enabled)

### Verify Service is Using Flag
1. Click on a failure flag (e.g., `dependency-dynamodb...`)
2. Scroll to **Services Using this Flag**
3. Your ECS service should be listed

**Success:** Service and failure flags are visible in Gremlin UI

---

## Step 9: Create and Test an Experiment

### Create Experiment in Gremlin UI
1. Click **Failure Flags** → **Experiments**
2. Click **New Experiment** button
3. Configure:
   - **Name:** `DynamoDB Latency Test`
   - **Failure Flag:** Select your dependency (e.g., `dependency-dynamodb...`)
   - **Service:** Select your ECS service
   - **Impact:** `100%` (all requests)
   - **Effect:** 
     - Type: `Latency`
     - Duration: `5000ms` (5 seconds)
   - **Schedule:** Run immediately
4. Click **Create** and **Start**

### Verify Experiment in Sidecar Logs
1. Go to CloudWatch → Sidecar log group
2. Refresh the latest log stream
3. **Search for:** `experiment` or `Matched flag`

**Expected log lines:**
```
[failure-flags-sidecar] Matched flag dependency-XXXX to experiment EXPERIMENT_ID
[https-dependency-proxy] Delaying according to experiment latency policy, delay: 5s, experiment: EXPERIMENT_ID
```

### Test with Traffic
1. Send a request to your application (same as Step 7)
2. **Expected:** Request takes ~5 seconds instead of <1 second

**Success:** Experiment is applying latency!


## Verification Checklist

Summary Checklist

```
□ Task definition downloaded and reviewed
□ Sidecar has only 4 env vars (SIDECAR_ENABLED, CONFIG_ARN, DEBUG, TRACE)
□ Sidecar does NOT have TEAM_CERTIFICATE, TEAM_ID, PROXY_ENABLED env vars
□ App container has HTTP_PROXY and HTTPS_PROXY
□ Task role identified from task definition
□ IAM policy found on task role (not execution role)
□ IAM policy has ssm:GetParameter permission
□ IAM policy has kms:Decrypt permission
□ Parameter Store config exists and is SecureString
□ Parameter has team_id, team_certificate, team_private_key
□ Parameter has dependency_proxy_enabled: true
□ Parameter has dependency_proxy_port: localhost:5034
□ Sidecar logs show "Loading configuration file from ARN"
□ Sidecar logs show "Registered with Gremlin"
□ Sidecar logs show effective configuration with proxy enabled
□ App logs show HTTP_PROXY and HTTPS_PROXY configured
□ Test traffic sent to application
□ Sidecar logs show "Establishing tunnel" for dependencies
□ Failure flags visible in Gremlin UI
□ Service listed under failure flag in Gremlin UI
□ Experiment created and started
□ Sidecar logs show "Matched flag" and "Delaying"
□ Test traffic shows latency applied
```

