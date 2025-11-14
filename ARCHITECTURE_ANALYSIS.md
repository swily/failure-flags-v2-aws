# Failure Flags Architecture Analysis

## 1. Method of Instrumentation: Proxy-Based (No Code Changes)

Based on the Gremlin documentation, we are using **"Failure Flags by Proxy"** method.

### What This Means:

**Proxy-Based Instrumentation:**
- Routes network traffic through a sidecar container/extension
- Intercepts traffic for experiment orchestration
- **Zero code changes required** in your application
- Works at the network layer, not application layer

**Contrast with SDK-Based:**
- SDK requires code instrumentation (`gremlin.invokeFailureFlag()`)
- Requires application redeployment for changes
- More granular control but higher integration cost

### Our Specific Implementation:

We use **Lambda Runtime API Proxy mode** which:
- Intercepts AWS Lambda Runtime API calls
- Deployed as a Lambda Extension (layer)
- Automatically creates failure flags without SDK calls
- Simplifies deployment to AWS Lambda

---

## 2. AWS Lambda Instructions Applicability

### YES - The AWS Lambda Documentation Applies to Us

**Why it applies:**

1. **We use the Gremlin Lambda Layer:**
   ```hcl
   layers = [
     "arn:aws:lambda:us-west-2:044815399860:layer:gremlin-lambda-v2-x86_64:4"
   ]
   ```

2. **We follow the configuration pattern:**
   - ✅ `FAILURE_FLAGS_ENABLED=1`
   - ✅ `GREMLIN_LAMBDA_ENABLED=1`
   - ✅ `GREMLIN_CONFIG_ARN` (SSM Parameter Store)

3. **We use the exact configuration file format:**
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
   labels:
     env: production
     project: my-project
   ```

### Key Difference: Configuration Storage

**Standard Lambda Docs:**
- Option 1: Environment variables directly
- Option 2: `GREMLIN_CONFIG_FILE` (bundled in deployment)
- Option 3: `GREMLIN_CONFIG_ARN` (AWS resources)

**Our Implementation:**
- We use **Option 3: `GREMLIN_CONFIG_ARN`** pointing to SSM Parameter Store
- This is explicitly documented: *"you can load configuration files from AWS resources like secretsmanager secrets and ssm parameters"*

### Why We Use SSM Parameter Store:

1. **Security:** Credentials encrypted with KMS
2. **Rotation:** Update config without redeploying Lambda
3. **Size:** Advanced tier supports >4KB (certificates are large)
4. **Best Practice:** Separates secrets from code

---

## 3. High-Level Architecture: How Our Failure Flags Work

### Layer 1: AWS Lambda Extension (Gremlin Layer)

```
┌─────────────────────────────────────────┐
│         AWS Lambda Function             │
│  ┌───────────────────────────────────┐  │
│  │     Your Application Code         │  │
│  │     (index.js)                    │  │
│  └───────────────────────────────────┘  │
│                   ↕                      │
│  ┌───────────────────────────────────┐  │
│  │   Gremlin Lambda Extension        │  │
│  │   (Layer v2.0.3)                  │  │
│  │                                   │  │
│  │   • Lambda Runtime API Proxy      │  │
│  │   • Dependency Proxy              │  │
│  │   • Config Loader                 │  │
│  └───────────────────────────────────┘  │
└─────────────────────────────────────────┘
```

**What the Extension Does:**

1. **Initialization Phase:**
   - Reads `GREMLIN_CONFIG_ARN` environment variable
   - Calls AWS SSM API to retrieve config from Parameter Store
   - Parses YAML configuration
   - Validates credentials (team_id, certificate, private_key)
   - Registers service with Gremlin API

2. **Runtime Phase:**
   - Intercepts Lambda Runtime API calls
   - Checks for active experiments
   - Applies fault injection if experiment matches
   - Forwards request to actual Lambda runtime

### Layer 2: Proxy Modes

Our configuration enables **two proxy modes**:

#### A. Lambda Runtime API Proxy (`lambda_proxy_enabled: true`)

```
External Request
      ↓
API Gateway
      ↓
Lambda Runtime API
      ↓
[Gremlin Proxy - Port 5033] ← Intercepts here
      ↓
Your Lambda Handler (index.js)
```

**What it intercepts:**
- Invocation requests
- Response handling
- Can inject: latency, errors, response manipulation

**Automatic Failure Flags Created:**
- `ingress` - For incoming requests
- `process` - For processing logic
- `response` - For outgoing responses

#### B. Dependency Proxy (`dependency_proxy_enabled: true`)

```
Your Lambda Code
      ↓
HTTP/HTTPS call to external service
      ↓
[Gremlin Proxy - Port 5034] ← Intercepts here
      ↓
External Dependency (API, Database, etc.)
```

**What it intercepts:**
- Outbound HTTP/HTTPS calls
- Can inject: network failures, latency, errors

**Automatic Failure Flags Created:**
- `dependency-<hostname>` - Per dependency
- `response` - General outbound traffic

### Layer 3: Configuration Flow

```
1. Lambda Cold Start
   ↓
2. Gremlin Extension Loads
   ↓
3. Reads GREMLIN_CONFIG_ARN env var
   ↓
4. Calls AWS SSM GetParameter API
   ↓
5. IAM validates permissions (ssm:GetParameter)
   ↓
6. SSM returns encrypted parameter
   ↓
7. KMS decrypts value
   ↓
8. Extension receives plain YAML
   ↓
9. Parses and validates config
   ↓
10. Registers with Gremlin API
    ↓
11. Starts proxy servers (5033, 5034)
    ↓
12. Ready to intercept traffic
```

### Layer 4: Experiment Execution

```
1. User creates experiment in Gremlin UI
   ↓
2. Gremlin API pushes config to extension
   ↓
3. Extension receives experiment definition
   ↓
4. Traffic flows through proxy
   ↓
5. Proxy checks: Does this match experiment?
   ↓
   YES → Apply fault injection
   NO  → Forward normally
   ↓
6. Extension reports metrics to Gremlin
```

### Complete Traffic Flow Example

**Scenario: API Gateway → Lambda → DynamoDB**

```
1. API Gateway Request
   ↓
2. Lambda Runtime API
   ↓
3. [Gremlin Lambda Proxy - Port 5033]
   ├─ Check for "ingress" experiment
   ├─ If active: inject latency/error
   └─ Forward to handler
   ↓
4. Your index.js handler executes
   ↓
5. Makes DynamoDB call (AWS SDK)
   ↓
6. [Gremlin Dependency Proxy - Port 5034]
   ├─ Check for "dependency-dynamodb" experiment
   ├─ If active: inject failure
   └─ Forward to DynamoDB
   ↓
7. DynamoDB responds
   ↓
8. Response flows back through proxies
   ↓
9. [Gremlin Lambda Proxy - Port 5033]
   ├─ Check for "response" experiment
   ├─ If active: modify response
   └─ Return to API Gateway
```

---

## 4. Failure Flags in Reliability Management

### YES - Failure Flags are Part of Reliability Management

Based on the Gremlin documentation, Failure Flags are a **core component** of Reliability Management.

### Reliability Management Structure:

```
Gremlin Reliability Management
├── Reliability Tests (Automated)
│   ├── Scalability Tests (CPU, Memory, Disk)
│   ├── Redundancy Tests (Host, Zone, DNS)
│   └── Dependency Tests (Failure, Latency, Cert Expiry)
│
├── Failure Flags (Application-Level)
│   ├── Proxy-based (our approach)
│   └── SDK-based
│
├── Chaos Engineering Experiments
│   ├── Infrastructure attacks
│   └── Network attacks
│
└── Scenarios (Orchestrated Tests)
    └── Multi-step reliability validation
```

### How Failure Flags Fit:

**1. Dependency Reliability Tests Use Failure Flags:**

From the documentation:
- **Dependency Failure Test:** "Drops all network traffic to a specific dependency"
- **Dependency Latency Test:** "Delays all network traffic to this dependency by 100ms"

These tests **use Failure Flags** to inject faults at the application level.

**2. Application-Layer Fault Injection:**

Reliability Management includes:
- **Infrastructure Layer:** Gremlin agent attacks (CPU, memory, network)
- **Application Layer:** Failure Flags (our Lambda implementation)

**3. Continuous Reliability Testing:**

Failure Flags enable:
- Automated dependency testing
- Service resilience validation
- Integration with Health Checks
- Scheduled reliability tests

### Our Lambda Implementation in Reliability Management:

```
Reliability Management Dashboard
├── Services
│   └── ff-v2-lambda-function-sean
│       ├── Health Checks (monitoring)
│       ├── Failure Flags (available)
│       │   ├── ingress
│       │   ├── process
│       │   ├── response
│       │   └── dependency-dynamodb
│       └── Reliability Tests (can run)
│           ├── Dependency: DynamoDB failure
│           ├── Dependency: DynamoDB latency
│           └── Custom scenarios
```

### Reliability Management Benefits:

1. **Quantify Reliability:**
   - Track service uptime
   - Measure recovery time
   - Monitor dependency health

2. **Automated Testing:**
   - Schedule regular reliability tests
   - Auto-run dependency checks
   - Continuous validation

3. **Visibility:**
   - Centralized dashboard
   - Track "Now Running" experiments
   - View historical test results

4. **Integration:**
   - Health Checks monitor impact
   - Failure Flags inject faults
   - Reliability Tests validate behavior

---

## Summary

### 1. Instrumentation Method
**Proxy-Based (No Code Changes)**
- Lambda Runtime API Proxy
- Dependency Proxy
- Zero application code modifications

### 2. AWS Lambda Docs Applicability
**YES - Fully Applicable**
- We use the Gremlin Lambda Layer
- We follow the configuration pattern
- We use `GREMLIN_CONFIG_ARN` (SSM Parameter Store)
- Only difference: We chose SSM over bundled config

### 3. Architecture Layers
1. **Extension Layer:** Gremlin Lambda Extension (v2.0.3)
2. **Proxy Layer:** Lambda API Proxy (5033) + Dependency Proxy (5034)
3. **Config Layer:** SSM Parameter Store → KMS → Extension
4. **Orchestration Layer:** Gremlin API → Extension → Traffic Interception

### 4. Reliability Management
**YES - Core Component**
- Failure Flags enable application-level reliability testing
- Integrates with Dependency Tests
- Part of comprehensive Reliability Management platform
- Enables continuous reliability validation

---

## Key Takeaways

1. **We use the official Gremlin Lambda approach** with SSM Parameter Store for config
2. **Proxy-based = No code changes** required in your Lambda function
3. **Two proxies running:** Lambda API (ingress) + Dependency (egress)
4. **Automatic failure flag creation** based on traffic patterns
5. **Fully integrated** with Gremlin Reliability Management platform
6. **Production-ready** with proper IAM, encryption, and monitoring
