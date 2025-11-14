# Configuration and SDK Clarification

## Question 1: What is the CONFIG_ARN Variable?

### Environment Variable Name
**`GREMLIN_CONFIG_ARN`** (exactly as we use it)

### What is the Value?
The value is an **ARN (Amazon Resource Name)** pointing to an AWS resource containing your configuration.

**Our Implementation:**
```bash
GREMLIN_CONFIG_ARN=arn:aws:ssm:us-west-2:856940208208:parameter/gremlin/config/ff-v2-sean
```

### What's Stored in the ARN?
The **entire config.yaml file content** is stored in the SSM Parameter.

**Example of what's in SSM Parameter `/gremlin/config/ff-v2-sean`:**
```yaml
debug: true
trace: true
lambda_proxy_enabled: true
lambda_proxy_port: :5033
dependency_proxy_enabled: true
dependency_proxy_port: localhost:5034
labels:
    env: sean-poc
    project: failure-flags-v2-lambda-poc
    region: us-west-2
team_id: 438c58ec-03db-47ac-8c58-ec03db67ac42
team_certificate: |
  -----BEGIN CERTIFICATE-----
  MIIBxxx...
  -----END CERTIFICATE-----
team_private_key: |
  -----BEGIN EC PRIVATE KEY-----
  MHcCAQEEI...
  -----END EC PRIVATE KEY-----
```

### How It Works:
1. Lambda starts with environment variable: `GREMLIN_CONFIG_ARN=arn:aws:ssm:...`
2. Gremlin Lambda Extension reads this variable
3. Extension calls `ssm:GetParameter` API
4. SSM returns the **full YAML content** as a string
5. Extension parses the YAML
6. Extension uses the config to register with Gremlin

---

## Question 2: Two Different Approaches for AWS Lambda

### YES - There Are TWO Distinct Approaches

You're absolutely correct! The documentation describes **two different methods** for using Failure Flags in AWS Lambda:

---

### Approach 1: PROXY MODE (What We Use) ✅

**Documentation:** https://www.gremlin.com/docs/using-failure-flags-by-proxy

**How It Works:**
- Uses Gremlin Lambda Extension (Layer)
- **NO CODE CHANGES** required
- Automatically intercepts traffic via proxies
- Creates failure flags automatically

**Configuration:**
```bash
# Required environment variables
FAILURE_FLAGS_ENABLED=1
GREMLIN_LAMBDA_ENABLED=1
GREMLIN_CONFIG_ARN=arn:aws:ssm:...
```

**What Happens:**
- Extension intercepts Lambda Runtime API calls
- Extension intercepts outbound HTTP/HTTPS calls
- Automatically creates failure flags: `ingress`, `process`, `response`, `dependency-*`
- **No `invokeFailureFlag()` calls needed in code**

**Our Implementation:**
```javascript
// index.js - NO Gremlin code needed!
exports.handler = async (event) => {
  // Your normal code
  const result = await dynamodb.putItem(params).promise();
  return { statusCode: 200, body: JSON.stringify(result) };
};
```

---

### Approach 2: SDK MODE (Alternative)

**Documentation:** https://www.gremlin.com/docs/failure-flags-installing-failure-flags-sdk

**How It Works:**
- Uses Gremlin Lambda Extension (Layer) **PLUS** SDK in code
- **REQUIRES CODE CHANGES** - must call `invokeFailureFlag()`
- Manual control over where failures are injected
- More granular targeting

**Configuration:**
```bash
# Required environment variables
FAILURE_FLAGS_ENABLED=1
GREMLIN_LAMBDA_ENABLED=1
GREMLIN_CONFIG_ARN=arn:aws:ssm:...
```

**What Happens:**
- Extension provides the backend infrastructure
- Your code explicitly calls SDK to check for experiments
- You define custom failure flag names
- More control but requires code changes

**SDK Implementation Example:**
```javascript
// index.js - WITH SDK code
const gremlin = require('@gremlin/failure-flags');

exports.handler = async (event) => {
  // Explicitly invoke failure flag
  await gremlin.invokeFailureFlag({
    name: 'dynamodb-put-item',
    labels: {
      table: 'my-table',
      operation: 'putItem'
    }
  });
  
  // Your normal code
  const result = await dynamodb.putItem(params).promise();
  return { statusCode: 200, body: JSON.stringify(result) };
};
```

---

## Key Differences: Proxy vs SDK

| Aspect | Proxy Mode (Our Approach) | SDK Mode |
|--------|---------------------------|----------|
| **Code Changes** | ❌ None required | ✅ Required |
| **Setup** | Layer + Config only | Layer + Config + SDK package |
| **Failure Flags** | Auto-created by traffic | Manually defined in code |
| **Control** | Network-level interception | Application-level control |
| **Granularity** | Per-service, per-dependency | Per-code-block, custom labels |
| **Maintenance** | Low (no code to update) | Higher (SDK calls in code) |
| **Best For** | Quick setup, no code access | Fine-grained control, specific logic |

---

## Can You Use Both Together?

**YES!** You can combine both approaches:

```javascript
const gremlin = require('@gremlin/failure-flags');

exports.handler = async (event) => {
  // Proxy mode automatically intercepts this invocation (ingress)
  
  // SDK mode for custom failure flag
  await gremlin.invokeFailureFlag({
    name: 'custom-business-logic',
    labels: { userId: event.userId }
  });
  
  // Proxy mode automatically intercepts this DynamoDB call (dependency)
  const result = await dynamodb.putItem(params).promise();
  
  return { statusCode: 200, body: JSON.stringify(result) };
  // Proxy mode automatically intercepts response
};
```

**Result:**
- Automatic failure flags: `ingress`, `response`, `dependency-dynamodb`
- Custom failure flag: `custom-business-logic`

---

## Why We Chose Proxy Mode

**Advantages for Our Use Case:**
1. ✅ **Zero code changes** - works with existing Lambda
2. ✅ **Automatic discovery** - creates failure flags from traffic
3. ✅ **Quick deployment** - just add layer and config
4. ✅ **Network-level** - intercepts all HTTP/HTTPS calls
5. ✅ **Easy maintenance** - no SDK version management

**When SDK Mode is Better:**
- Need failure flags in specific code paths
- Want custom failure flag names
- Need to pass dynamic labels from application logic
- Testing specific business logic (not just network calls)

---

## Documentation Links

### Proxy Mode (Our Approach):
- **Main Guide:** https://www.gremlin.com/docs/using-failure-flags-by-proxy
- **Lambda Setup:** https://www.gremlin.com/docs/failure-flags-lambda
- **Proxy Modes:** https://www.gremlin.com/docs/using-failure-flags-by-proxy#proxy-modes

### SDK Mode (Alternative):
- **Installing SDK:** https://www.gremlin.com/docs/failure-flags-installing-failure-flags-sdk
- **Running Experiments:** https://www.gremlin.com/docs/failure-flags-experiments
- **Node.js Tutorial:** https://www.gremlin.com/community/tutorials/how-to-run-a-chaos-engineering-experiment-on-aws-lambda-using-failure-flags

### Configuration:
- **Lambda Extension:** https://www.gremlin.com/docs/failure-flags-lambda#installing-the-gremlin-lambda-agent-on-aws-lambda
- **Environment Variables:** https://www.gremlin.com/docs/failure-flags-lambda#setting-required-environment-variables

---

## Summary

### Your Questions Answered:

**Q1: What is the CONFIG_ARN variable called?**
- **A:** `GREMLIN_CONFIG_ARN` (environment variable)

**Q2: What is the value of it?**
- **A:** ARN pointing to SSM Parameter: `arn:aws:ssm:us-west-2:ACCOUNT:parameter/gremlin/config/NAME`

**Q3: Does it contain the entirety of config.yaml?**
- **A:** YES - the entire YAML file content is stored as the parameter value

**Q4: Are there two ways to configure Lambda?**
- **A:** YES - Proxy Mode (automatic, no code) vs SDK Mode (manual, with code)

**Q5: What's the difference?**
- **A:** 
  - **Proxy:** Network interception, auto failure flags, no code changes
  - **SDK:** Application-level, custom failure flags, requires `invokeFailureFlag()` calls

**Q6: Which do we use?**
- **A:** We use **Proxy Mode** (Lambda Runtime API Proxy + Dependency Proxy)

**Q7: Can we use both?**
- **A:** YES - you can combine proxy mode with SDK calls for maximum control
