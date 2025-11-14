# Lambda Extension vs SDK: What Failure Flags Do You Get?

## Your Question: Extension Only vs Extension + SDK

### The Lambda Extension Has TWO Modes Built-In

The Gremlin Lambda Extension (the layer) **includes BOTH capabilities**:

1. **Proxy Mode** (automatic, no code changes)
2. **SDK Backend** (for manual `invokeFailureFlag()` calls)

---

## What You Get With JUST the Extension (Our Setup)

### Configuration:
```bash
# Just these environment variables
FAILURE_FLAGS_ENABLED=1
GREMLIN_LAMBDA_ENABLED=1
GREMLIN_CONFIG_ARN=arn:aws:ssm:...

# Our config.yaml enables proxy mode
lambda_proxy_enabled: true
dependency_proxy_enabled: true
```

### Automatic Failure Flags Created:

**YES - You get 3 automatic failure flags** (like the proxy docs say):

1. **`ingress`** - Incoming Lambda invocations
2. **`process`** - Lambda processing/execution
3. **`response`** - Outgoing Lambda responses

**PLUS:**

4. **`dependency-<hostname>`** - For each HTTP/HTTPS dependency your Lambda calls
   - Example: `dependency-dynamodb.us-west-2.amazonaws.com`
   - Example: `dependency-api.example.com`

### Evidence from Our Logs:

```
[gremlin-lambda] [lambda-proxy] [debug] Failure Flag ingress Invoke results - impacted false
[gremlin-lambda] [lambda-proxy] [debug] Failure Flag process Invoke results - impacted false
[gremlin-lambda] [lambda-proxy] Failure Flag Invoke response results - impacted true
```

These are the **automatic failure flags** created by proxy mode!

---

## What the Extension Actually Contains

The Gremlin Lambda Layer (`arn:aws:lambda:us-west-2:044815399860:layer:gremlin-lambda-v2-x86_64:4`) includes:

```
/opt/
├── bootstrap              # Lambda extension binary
├── extensions/
│   └── gremlin-lambda    # The actual extension
└── lib/
    └── (shared libraries)
```

### What's Inside the Extension:

1. **Lambda Runtime API Proxy** (port 5033)
   - Intercepts Lambda invocations
   - Creates `ingress`, `process`, `response` flags
   - Works WITHOUT any code changes

2. **HTTP/HTTPS Dependency Proxy** (port 5034)
   - Intercepts outbound HTTP calls
   - Creates `dependency-*` flags
   - Works WITHOUT any code changes

3. **SDK Backend Server**
   - Listens for SDK calls from your code
   - Handles `invokeFailureFlag()` requests
   - Only used if you add SDK to your code

4. **Configuration Loader**
   - Reads environment variables
   - Loads from SSM/Secrets Manager
   - Parses YAML config

5. **Gremlin API Client**
   - Registers service
   - Fetches experiments
   - Reports metrics

---

## Two Ways to Use the Same Extension

### Approach 1: Extension Only (Proxy Mode) - What We Do

**Setup:**
- Add layer to Lambda
- Set environment variables
- Enable proxy mode in config

**Code:**
```javascript
// NO Gremlin code needed!
exports.handler = async (event) => {
  // Your normal code
  const result = await dynamodb.putItem(params).promise();
  return { statusCode: 200, body: JSON.stringify(result) };
};
```

**Failure Flags Created:**
- ✅ `ingress` (automatic)
- ✅ `process` (automatic)
- ✅ `response` (automatic)
- ✅ `dependency-dynamodb.us-west-2.amazonaws.com` (automatic)

**How It Works:**
```
API Gateway Request
    ↓
Lambda Runtime API
    ↓
[Extension intercepts - port 5033]
    ├─ Checks for "ingress" experiment
    └─ Forwards to your handler
    ↓
Your handler executes
    ↓
Makes DynamoDB call
    ↓
[Extension intercepts - port 5034]
    ├─ Checks for "dependency-dynamodb" experiment
    └─ Forwards to DynamoDB
    ↓
Response flows back
    ↓
[Extension intercepts - port 5033]
    ├─ Checks for "response" experiment
    └─ Returns to API Gateway
```

---

### Approach 2: Extension + SDK (Hybrid Mode)

**Setup:**
- Add layer to Lambda
- Set environment variables
- Enable proxy mode in config
- **ALSO install SDK:** `npm install @gremlin/failure-flags`

**Code:**
```javascript
const gremlin = require('@gremlin/failure-flags');

exports.handler = async (event) => {
  // Manual SDK call for custom failure flag
  await gremlin.invokeFailureFlag({
    name: 'custom-business-logic',
    labels: { userId: event.userId }
  });
  
  // Your normal code
  const result = await dynamodb.putItem(params).promise();
  return { statusCode: 200, body: JSON.stringify(result) };
};
```

**Failure Flags Created:**
- ✅ `ingress` (automatic from proxy)
- ✅ `process` (automatic from proxy)
- ✅ `response` (automatic from proxy)
- ✅ `dependency-dynamodb.us-west-2.amazonaws.com` (automatic from proxy)
- ✅ `custom-business-logic` (manual from SDK)

**How It Works:**
```
API Gateway Request
    ↓
[Extension proxy intercepts - automatic]
    ↓
Your handler executes
    ↓
SDK call: invokeFailureFlag('custom-business-logic')
    ↓
[Extension SDK backend handles it]
    ├─ Checks for "custom-business-logic" experiment
    └─ Returns to your code
    ↓
Makes DynamoDB call
    ↓
[Extension proxy intercepts - automatic]
    ↓
Response
```

---

## "Build Your Own Lambda Layer" Section

### What This Means:

The documentation mentions building your own layer because:

1. **Layer Limit:** AWS allows max 5 layers per Lambda
2. **Corporate Policies:** Some orgs require internal artifact repositories
3. **Custom Packaging:** Want to bundle extension with other tools

### What You're Building:

You're **NOT building the extension from source**. You're:
- Downloading the pre-built `gremlin-lambda` binary
- Packaging it into your own layer ZIP
- Uploading to your AWS account

### Download Location:

```bash
# Get the latest version
curl -O https://assets.gremlin.com/packages/gremlin-lambda/latest/x86_64/layer-gremlin-lambda.zip

# Or specific version
curl -O https://assets.gremlin.com/packages/gremlin-lambda/v2.0.3/x86_64/layer-gremlin-lambda.zip
```

### Why You'd Do This:

- Combine with other layers
- Host in your own S3 bucket
- Apply corporate security scanning
- Version control in your infrastructure

### You Still Get the Same Thing:

Whether you use:
- Gremlin's public layer: `arn:aws:lambda:us-west-2:044815399860:layer:gremlin-lambda-v2-x86_64:4`
- Your own layer: `arn:aws:lambda:us-west-2:YOUR_ACCOUNT:layer:my-gremlin-layer:1`

**You get the EXACT SAME extension binary with the SAME capabilities.**

---

## Summary

### Your Question: "If you just do the extension, what do you get?"

**Answer:** You get **BOTH** proxy mode AND SDK backend in the same extension:

**Proxy Mode (Automatic):**
- ✅ 3 failure flags: `ingress`, `process`, `response`
- ✅ Plus `dependency-*` for each HTTP call
- ✅ No code changes needed
- ✅ Works immediately

**SDK Backend (Optional):**
- ✅ Ready to handle SDK calls
- ✅ Only used if you install SDK package
- ✅ Allows custom failure flags
- ✅ Requires code changes

### Our Setup:

We use **Extension Only (Proxy Mode)**:
- Layer provides the extension
- Config enables proxy mode
- Automatic failure flags created
- No SDK code needed

### The "Build Your Own Layer" Part:

- Means downloading pre-built binary
- Packaging into your own layer
- NOT building from source
- Same functionality either way

---

## Verification

Check your Gremlin UI at https://app.gremlin.com/services

You should see your Lambda with these failure flags:
- `ingress`
- `process`
- `response`
- `dependency-*` (if Lambda makes HTTP calls)

These are **automatically created** by the extension's proxy mode, without any SDK code!
