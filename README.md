# 🚧 API Gateway + Lambda Example (Testing/POC Only)

> **⚠️ Warning:**  
> This Terraform and JavaScript code is **not intended for production**. It lacks best practices for deploying API Gateway and Lambda functions. Use for **testing and experimentation only**. 

---

## 🛠 Requirements

-Opentofu/Terraform (use tofu if you are using the ffpoc helper script)
  - Create a terraform.tfvars with the content of your name_suffix or supply it via CLI: name_suffix = "foo"
- An AWS account configured with permissions to provision:
  - DynamoDB tables  
  - Lambda functions  
  - API Gateway resources  
- [Node.js](https://nodejs.org/) with `npm` (optional but recommended)
- A Gremlin config file (`config.yaml`)

-Perl 5 (optional)
  - Only required for ffpoc helper script (tested against 5.38)

---

## 📦 Setup

1. **Install dependencies and initialize Terraform**

   From the project root:

   ```bash
   terraform init
   npm install
   ```

   > Note: `node_modules` is included in the repo for environments without `npm`. 

2. **Place your Gremlin config**

   Write your `config.yaml` (you can use the agent config.yaml to get your keys, there is an example config in this repo with additional failure flags considerations) and place it in the project root directory.

   You may wish to add labels to your config.yaml for more granular experiment targeting:
   ```bash
   ## Failure Flags Service Labels - Add labels to identify unique deployments.
labels:
    env: UAT
    project: failure-flags-lambda-poc
    ```

---

## 📦 Prepare Lambda Bundle

Before first use and anytime code changes (or run 'ffpoc -b'):

```bash
zip -r function.zip index.js node_modules config.yaml package.json package-lock.json
```

This is necessary because Terraform uses:

```hcl
source_code_hash = filebase64sha256("function.zip")
```

to detect changes and trigger Lambda redeploys.

---

## 🚀 Deploy

Run:

```bash
terraform apply
```

Terraform will detect code changes and redeploy the Lambda function.

---

## 🧪 Testing the Endpoint

**⚠️ Before failure flags appear in the Gremlin UI, you must hit the associated code paths!**

It can be handy to put the invocation URL in an environment variable to simplify curl commands, e.g.:
```bash
export APIGW_INVOKE_URL=$(terraform output -raw invoke_url)
```

### POST Example

Write to DynamoDB (add *anything* to the path after the API Gateway URL to trigger the experiment granularity):

```bash
export APIGW_INVOKE_URL=$(terraform output -raw invoke_url)

curl -X POST \
  -H "Content-Type: application/json" \
  -d '{"message": "hello Failure Flags"}' \
  $APIGW_INVOKE_URL/message
```

### GET Example

Query by ID returned from the POST:

```bash
curl https://$APIGW_INVOKE_URL.execute-api.us-west-2.amazonaws.com/poc/message?id=<message-id>
```

Replace `<your-api-id>` and `<message-id>` with actual values.

### FFPOC - Helper Script

I've included a helper script to simplify manually POSTing messages and receiving payloads.
It expects the 'tofu' binary to be present to set the $APIGW_INVOKE_URL. You can modify this to terraform instead if that's what you're using (I use an alias).
You can simply run `perl ffpoc -g` or equivalent and not need to mess with your $PATH

Use the following to POST a message to be written to DynamoDB:
```bash
ffpoc -p "Hello World"
```

This will set the $APIGW_INVOKE_URL for the script, and write the response to the same repo in ffpoc-cache.json for subsequent GET requests via:
```bash
ffpoc -g
```

You can redeploy your files with this shortcut, which rezips everything to be deployed as a lambda function:
```bash
ffpoc -b
```