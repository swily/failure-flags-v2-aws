# ECS Failure Flags Deployment Verification Guide

This guide helps you verify that your Gremlin Failure Flags deployment on AWS ECS is working correctly.

## Prerequisites

- AWS CLI configured with correct account credentials
- Access to Gremlin UI with the correct Team ID
- ECS service deployed and running

---

## Step 1: Verify AWS Account & Region

**Check you're in the correct AWS account:**

```bash
aws sts get-caller-identity
```

**Expected Output:**
```json
{
    "Account": "YOUR_ACCOUNT_ID"
}
```

**Set your region:**
```bash
export AWS_REGION=us-west-2  # or your region
```

---

## Step 2: Verify ECS Infrastructure

**Check ECS cluster exists:**

```bash
aws ecs describe-clusters \
  --clusters YOUR_CLUSTER_NAME \
  --region $AWS_REGION \
  --query 'clusters[0].{Name:clusterName,Status:status,RunningTasks:runningTasksCount}'
```

**Expected Output:**
```json
{
    "Name": "your-cluster-name",
    "Status": "ACTIVE",
    "RunningTasks": 2
}
```

**Check ECS service is running:**

```bash
aws ecs describe-services \
  --cluster YOUR_CLUSTER_NAME \
  --services YOUR_SERVICE_NAME \
  --region $AWS_REGION \
  --query 'services[0].{Status:status,Desired:desiredCount,Running:runningCount,RolloutState:deployments[0].rolloutState}'
```

**Expected Output:**
```json
{
    "Status": "ACTIVE",
    "Desired": 2,
    "Running": 2,
    "RolloutState": "COMPLETED"
}
```

---

## Step 3: Verify Parameter Store Configuration

**Check config exists in Parameter Store:**

```bash
aws ssm get-parameter \
  --name /gremlin/failure-flags-config \
  --with-decryption \
  --region $AWS_REGION \
  --query 'Parameter.Value' \
  --output text | head -5
```

**Expected Output:**
```yaml
team_id: YOUR_TEAM_ID

team_certificate: |
  -----BEGIN CERTIFICATE-----
```

**Verify team_id, team_certificate, and team_private_key are present.**

---

## Step 4: Verify IAM Permissions

**Check task role has SSM permissions:**

```bash
aws iam list-attached-role-policies \
  --role-name YOUR_TASK_ROLE_NAME \
  --query 'AttachedPolicies[*].PolicyName'
```

**Expected Output:** Should include a policy with "ssm" in the name.

**⚠️ CRITICAL:** The SSM policy must be attached to the **task role** (not task execution role).

---

## Step 5: Verify Sidecar Startup - Configuration Loading

**Get sidecar logs:**

```bash
aws logs tail /ecs/YOUR_SIDECAR_LOG_GROUP \
  --since 10m \
  --region $AWS_REGION \
  --format short | grep -E "(Loading|configuration|ARN)"
```

**Expected Output:**
```
[failure-flags-sidecar] Loading configuration file from ARN: arn:aws:ssm:REGION:ACCOUNT:parameter/gremlin/failure-flags-config
[failure-flags-sidecar] [debug] GREMLIN_CONFIG_ARN=arn:aws:ssm:REGION:ACCOUNT:parameter/gremlin/failure-flags-config
```

**❌ If you see:** `AccessDeniedException` or `not authorized to perform: ssm:GetParameter`
- **Fix:** Attach SSM policy to the **task role** (not execution role)

---

## Step 6: Verify Sidecar Startup - Gremlin Registration

**Check for Gremlin registration:**

```bash
aws logs tail /ecs/YOUR_SIDECAR_LOG_GROUP \
  --since 10m \
  --region $AWS_REGION \
  --format short | grep -i "registered"
```

**Expected Output:**
```
[failure-flags-sidecar] Registered with Gremlin Data Plane API, roundtrip in XXms, agent ID: XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX
```

**✅ Success Indicator:** You see an agent ID

**❌ If you don't see registration:**
- Check team_id, team_certificate, and team_private_key in Parameter Store
- Verify credentials are valid (not expired)

---

## Step 7: Verify Sidecar Startup - Team ID & Proxy Config

**Check effective configuration:**

```bash
aws logs tail /ecs/YOUR_SIDECAR_LOG_GROUP \
  --since 10m \
  --region $AWS_REGION \
  --format short | grep "Effective configuration"
```

**Expected Output:**
```json
{
  "TeamID":"YOUR_TEAM_ID",
  "Certificate":"redacted value (XXX characters)",
  "PrivateKey":"redacted value (XXX characters)",
  "HTTPConnectProxyEnabled":true,
  "HTTPConnectProxyPort":"localhost:5034"
}
```

**✅ Verify:**
- `TeamID` matches your Gremlin team
- `Certificate` and `PrivateKey` show as "redacted" (security working!)
- `HTTPConnectProxyEnabled: true`
- `HTTPConnectProxyPort: "localhost:5034"`

---

## Step 8: Verify App Container - Proxy Configuration

**Check app logs for proxy setup:**

```bash
aws logs tail /ecs/YOUR_APP_LOG_GROUP \
  --since 10m \
  --region $AWS_REGION \
  --format short | grep -i proxy
```

**Expected Output:**
```
Configuring AWS SDK with proxy...
HTTPS_PROXY: http://localhost:5034
HTTP_PROXY: http://localhost:5034
```

**✅ Success Indicator:** App is configured to route traffic through sidecar proxy

---

## Step 9: Verify Failure Flags in Gremlin UI

**Go to Gremlin UI:**

1. Navigate to: https://app.gremlin.com/failure-flags/services
2. **Verify you're in the correct team** (check team selector in top-right)
3. Look for your service (usually named after your ECS service or task family)

**Expected: You should see failure flags like:**
- `dependency-dynamodb.REGION.amazonaws.com` (if using DynamoDB)
- `dependency-HOSTNAME` (for other dependencies)
- `http-ingress` (if ingress proxy enabled)

**Click on a failure flag to see:**
- **Services Using this Flag:** Your ECS service name should be listed

**❌ If no failure flags appear:**
- Wait 2-3 minutes (flags are created after first traffic)
- Generate traffic to your application
- Check sidecar is publishing observations: `grep "Published observations" logs`

---

## Step 10: Generate Traffic & Verify Interception

**Send test traffic:**

```bash
curl -X POST http://YOUR_LOAD_BALANCER_DNS/endpoint \
  -H "Content-Type: application/json" \
  -d '{"test":"data"}'
```

**Check sidecar logs for interception:**

```bash
aws logs tail /ecs/YOUR_SIDECAR_LOG_GROUP \
  --since 2m \
  --region $AWS_REGION \
  --format short | grep -i "tunnel\|dependency"
```

**Expected Output:**
```
[https-dependency-proxy] [debug] Establishing tunnel to dynamodb.REGION.amazonaws.com:443
[https-dependency-proxy] [debug] Tunnel established: 127.0.0.1:XXXXX <-> dynamodb.REGION.amazonaws.com:443
```

**✅ Success Indicator:** Sidecar is intercepting dependency calls

---

## Step 11: Create & Verify Experiment

**In Gremlin UI:**

1. Go to: https://app.gremlin.com/failure-flags/experiments
2. Click **"New Experiment"**
3. Configure:
   - **Failure Flag:** Select your dependency (e.g., `dependency-dynamodb...`)
   - **Service:** Your ECS service
   - **Impact:** 100%
   - **Effect:** Latency, 5000ms
4. **Start the experiment**

**Verify in sidecar logs:**

```bash
aws logs tail /ecs/YOUR_SIDECAR_LOG_GROUP \
  --follow \
  --region $AWS_REGION \
  --format short | grep -i "experiment\|latency\|delay"
```

**Expected Output:**
```
[failure-flags-sidecar] Matched flag dependency-XXXX to experiment EXPERIMENT_ID
[https-dependency-proxy] Delaying according to experiment latency policy, delay: 5s, experiment: EXPERIMENT_ID
```

**Test with traffic:**

```bash
time curl -X POST http://YOUR_LOAD_BALANCER_DNS/endpoint \
  -H "Content-Type: application/json" \
  -d '{"test":"experiment"}'
```

**Expected:** Request takes ~5 seconds (instead of <1 second)

---

## Troubleshooting Common Issues

### Issue: "AccessDeniedException" in sidecar logs

**Cause:** SSM policy attached to wrong role

**Fix:**
```bash
# Attach to TASK role (not execution role)
aws iam attach-role-policy \
  --role-name YOUR_TASK_ROLE \
  --policy-arn arn:aws:iam::ACCOUNT:policy/YOUR_SSM_POLICY
```

### Issue: No failure flags in Gremlin UI

**Causes:**
1. Wrong team selected in UI
2. No traffic generated yet
3. Sidecar not publishing observations

**Fix:**
- Verify team ID in logs matches UI
- Generate traffic to your app
- Check: `grep "Published observations" sidecar_logs`

### Issue: Experiment not applying

**Causes:**
1. Wrong service selected in experiment
2. Experiment not started
3. Sidecar cache not refreshed

**Fix:**
- Verify service name matches in UI and logs
- Check experiment status is "Running"
- Wait 15 seconds for sidecar to refresh experiments

### Issue: App not routing through proxy

**Cause:** HTTP_PROXY/HTTPS_PROXY not set

**Fix:** Verify environment variables in task definition:
```json
{
  "name": "HTTP_PROXY",
  "value": "http://localhost:5034"
},
{
  "name": "HTTPS_PROXY",
  "value": "http://localhost:5034"
}
```

---

## Quick Verification Checklist

- [ ] ECS cluster ACTIVE with running tasks
- [ ] Parameter Store config exists with team_id, certificate, private key
- [ ] SSM policy attached to **task role**
- [ ] Sidecar logs show: "Loading configuration file from ARN"
- [ ] Sidecar logs show: "Registered with Gremlin Data Plane API"
- [ ] Sidecar logs show: TeamID in effective configuration
- [ ] App logs show: HTTP_PROXY and HTTPS_PROXY configured
- [ ] Failure flags visible in Gremlin UI
- [ ] Service listed under failure flag in UI
- [ ] Sidecar logs show: "Establishing tunnel to DEPENDENCY"
- [ ] Experiment logs show: "Matched flag" and "Delaying according to experiment"
- [ ] Traffic timing confirms latency injection

---

## Success Criteria

**Your deployment is working if:**

1. ✅ Sidecar registers with Gremlin (agent ID in logs)
2. ✅ Failure flags appear in Gremlin UI
3. ✅ Your service is listed under the failure flag
4. ✅ Sidecar intercepts dependency calls (tunnel logs)
5. ✅ Experiments apply latency (delay logs + timing verification)

**You're ready to run chaos experiments!** 🎉
