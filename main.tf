provider "aws" {
  region = "us-west-2"
}

data "aws_region" "current" {}

variable "name_suffix" {
  description = "Suffix for resource names. Required in order to avoid duplication errors."
  type        = string
}

resource "aws_iam_role" "lambda_exec" {
  name = "lambda_exec_role_ff_v2_${var.name_suffix}"

  assume_role_policy = jsonencode({
    Version = "2012-10-17",
    Statement = [{
      Action = "sts:AssumeRole",
      Effect = "Allow",
      Principal = {
        Service = "lambda.amazonaws.com"
      }
    }]
  })
}

resource "aws_iam_policy" "dynamo_policy" {
  name = "lambda-dynamo-access-ff-v2-${var.name_suffix}"
  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Effect = "Allow",
        Action = [
          "dynamodb:GetItem",
          "dynamodb:PutItem",
          "dynamodb:UpdateItem",
          "dynamodb:DeleteItem"
        ],
        Resource = aws_dynamodb_table.ff_table.arn
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "lambda_dynamo_attach" {
  role       = aws_iam_role.lambda_exec.name
  policy_arn = aws_iam_policy.dynamo_policy.arn
}


resource "aws_iam_role_policy_attachment" "lambda_basic_exec" {
  role       = aws_iam_role.lambda_exec.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_lambda_function" "ff_lambda_function" {
  function_name = "ff-v2-lambda-function-${var.name_suffix}"
  role          = aws_iam_role.lambda_exec.arn
  handler       = "index.handler"
  runtime       = "nodejs18.x"

  filename         = "function.zip"
  source_code_hash = filebase64sha256("function.zip")

  environment {
    variables = {
      # Setting due to error in Cloudwatch
      AWS_LAMBDA_EXEC_WRAPPER = "/opt/bootstrap"
      FAILURE_FLAGS_ENABLED  = "1"
      GREMLIN_LAMBDA_ENABLED = "1"
      GREMLIN_CONFIG_FILE    = "/var/task/config.yaml"
      TABLE_NAME          = aws_dynamodb_table.ff_table.name
      # This will show debug information, all associated entries will be prefixed [gremlin-lambda]
      GREMLIN_DEBUG = "true"
    }
  }

  # Add the gremlin sidecar lambda layer appropriate for your region. List is here:
  # https://www.gremlin.com/docs/failure-flags-lambda#/adding-the-gremlin-lambda-extension-to-your-lambda-function
  layers = [
    "arn:aws:lambda:us-west-2:044815399860:layer:gremlin-lambda-v2-x86_64:4"
  ]
}

resource "aws_api_gateway_rest_api" "ff_rest_api_gateway" {
  name        = "ff-v2-rest-api-gateway-${var.name_suffix}"
  description = "Example API Gateway for Failure Flags"
}

resource "aws_dynamodb_table" "ff_table" {
  name         = "ff-v2-table-${var.name_suffix}"
  # reads are .125 per million read request (4kb) units; writes (1kb) are .625 per million
  # https://aws.amazon.com/dynamodb/pricing/on-demand/
  billing_mode = "PAY_PER_REQUEST"

  hash_key = "id"

  attribute {
    name = "id"
    type = "S"
  }
  
}


resource "aws_api_gateway_resource" "proxy" {
  rest_api_id = aws_api_gateway_rest_api.ff_rest_api_gateway.id
  parent_id   = aws_api_gateway_rest_api.ff_rest_api_gateway.root_resource_id
  path_part   = "{proxy+}"
}

resource "aws_api_gateway_method" "proxy_method" {
  rest_api_id   = aws_api_gateway_rest_api.ff_rest_api_gateway.id
  resource_id   = aws_api_gateway_resource.proxy.id
  http_method   = "ANY"
  authorization = "NONE"
}

resource "aws_api_gateway_integration" "lambda_integration" {
  rest_api_id             = aws_api_gateway_rest_api.ff_rest_api_gateway.id
  resource_id             = aws_api_gateway_resource.proxy.id
  http_method             = aws_api_gateway_method.proxy_method.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.ff_lambda_function.invoke_arn
}

resource "aws_lambda_permission" "apigw" {
  statement_id  = "AllowAPIGatewayInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.ff_lambda_function.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.ff_rest_api_gateway.execution_arn}/*/*"
}

resource "aws_api_gateway_deployment" "ff_deployment" {
  depends_on  = [aws_api_gateway_integration.lambda_integration]
  rest_api_id = aws_api_gateway_rest_api.ff_rest_api_gateway.id
}

resource "aws_api_gateway_stage" "ff_deployment_stage" {
  deployment_id = aws_api_gateway_deployment.ff_deployment.id
  rest_api_id   = aws_api_gateway_rest_api.ff_rest_api_gateway.id
  stage_name    = "poc"
}

output "invoke_url" {
  value = "https://${aws_api_gateway_rest_api.ff_rest_api_gateway.id}.execute-api.${data.aws_region.current.name}.amazonaws.com/${aws_api_gateway_stage.ff_deployment_stage.stage_name}"
}


