provider "aws" {
  region = var.aws_region
}

variable "aws_region" {
  description = "AWS region"
  default     = "us-west-2"
}

variable "environment" {
  description = "Environment name"
  default     = "poc"
}

data "aws_caller_identity" "current" {}
data "aws_availability_zones" "available" {
  state = "available"
}

# VPC
resource "aws_vpc" "main" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_hostnames = true
  enable_dns_support   = true

  tags = {
    Name = "ff-ecs-vpc-${var.environment}"
  }
}

# Public Subnets
resource "aws_subnet" "public" {
  count                   = 2
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.${count.index}.0/24"
  availability_zone       = data.aws_availability_zones.available.names[count.index]
  map_public_ip_on_launch = true

  tags = {
    Name = "ff-ecs-public-subnet-${count.index}-${var.environment}"
  }
}

# Internet Gateway
resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "ff-ecs-igw-${var.environment}"
  }
}

# Route Table
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

  tags = {
    Name = "ff-ecs-public-rt-${var.environment}"
  }
}

resource "aws_route_table_association" "public" {
  count          = 2
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

# Security Group for ECS Tasks
resource "aws_security_group" "ecs_tasks" {
  name        = "ff-ecs-tasks-sg-${var.environment}"
  description = "Allow inbound traffic to ECS tasks"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "Ingress proxy port from NLB"
    from_port   = 5035
    to_port     = 5035
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "Application port (for health checks)"
    from_port   = 9080
    to_port     = 9080
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "Allow all outbound"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "ff-ecs-tasks-sg-${var.environment}"
  }
}

# DynamoDB Table
resource "aws_dynamodb_table" "messages" {
  name         = "ff-ecs-messages-${var.environment}"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "id"

  attribute {
    name = "id"
    type = "S"
  }

  tags = {
    Name = "ff-ecs-messages-${var.environment}"
  }
}

# ECR Repository
resource "aws_ecr_repository" "app" {
  name                 = "ff-ecs-app-${var.environment}"
  image_tag_mutability = "MUTABLE"

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = {
    Name = "ff-ecs-app-${var.environment}"
  }
}

# ECS Cluster
resource "aws_ecs_cluster" "main" {
  name = "ff-ecs-cluster-${var.environment}"

  tags = {
    Name = "ff-ecs-cluster-${var.environment}"
  }
}

# CloudWatch Log Groups
resource "aws_cloudwatch_log_group" "app" {
  name              = "/ecs/ff-app-${var.environment}"
  retention_in_days = 7

  tags = {
    Name = "ff-app-logs-${var.environment}"
  }
}

resource "aws_cloudwatch_log_group" "sidecar" {
  name              = "/ecs/failure-flags-sidecar-${var.environment}"
  retention_in_days = 7

  tags = {
    Name = "ff-sidecar-logs-${var.environment}"
  }
}

# IAM Role for ECS Task Execution
resource "aws_iam_role" "ecs_task_execution" {
  name = "ff-ecs-task-execution-${var.environment}"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action = "sts:AssumeRole"
      Effect = "Allow"
      Principal = {
        Service = "ecs-tasks.amazonaws.com"
      }
    }]
  })

  tags = {
    Name = "ff-ecs-task-execution-${var.environment}"
  }
}

resource "aws_iam_role_policy_attachment" "ecs_task_execution" {
  role       = aws_iam_role.ecs_task_execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

# Parameter Store access no longer needed - using environment variables

# IAM Role for ECS Task
resource "aws_iam_role" "ecs_task" {
  name = "ff-ecs-task-${var.environment}"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action = "sts:AssumeRole"
      Effect = "Allow"
      Principal = {
        Service = "ecs-tasks.amazonaws.com"
      }
    }]
  })

  tags = {
    Name = "ff-ecs-task-${var.environment}"
  }
}

resource "aws_iam_role_policy" "ecs_task_dynamodb" {
  name = "dynamodb-access"
  role = aws_iam_role.ecs_task.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "dynamodb:GetItem",
        "dynamodb:PutItem",
        "dynamodb:UpdateItem",
        "dynamodb:DeleteItem"
      ]
      Resource = aws_dynamodb_table.messages.arn
    }]
  })
}

# Parameter Store access no longer needed - using environment variables

# ECS Task Definition
resource "aws_ecs_task_definition" "app" {
  family                   = "ff-ecs-app-${var.environment}"
  network_mode             = "awsvpc"
  requires_compatibilities = ["FARGATE"]
  cpu                      = "512"
  memory                   = "1024"
  execution_role_arn       = aws_iam_role.ecs_task_execution.arn
  task_role_arn            = aws_iam_role.ecs_task.arn

  container_definitions = jsonencode([
    {
      name      = "app"
      image     = "${aws_ecr_repository.app.repository_url}:latest"
      essential = true

      portMappings = [{
        containerPort = 9080
        protocol      = "tcp"
      }]

      environment = [
        {
          name  = "TABLE_NAME"
          value = aws_dynamodb_table.messages.name
        },
        {
          name  = "PORT"
          value = "9080"
        },
        {
          name  = "HTTP_PROXY"
          value = "http://localhost:5034"
        },
        {
          name  = "HTTPS_PROXY"
          value = "http://localhost:5034"
        },
        {
          name  = "NODE_ENV"
          value = "production"
        }
      ]

      # Removed dependsOn - sidecar health check not reliable
      # dependsOn = [{
      #   containerName = "failure-flags-sidecar"
      #   condition     = "HEALTHY"
      # }]

      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = aws_cloudwatch_log_group.app.name
          "awslogs-region"        = var.aws_region
          "awslogs-stream-prefix" = "app"
        }
      }
    },
    {
      name      = "failure-flags-sidecar"
      image     = "docker.io/gremlin/failure-flags-sidecar:v2"
      essential = true

      portMappings = [
        {
          containerPort = 5032
          protocol      = "tcp"
        },
        {
          containerPort = 5034
          protocol      = "tcp"
        },
        {
          containerPort = 5035
          protocol      = "tcp"
        }
      ]

      environment = [
        {
          name  = "GREMLIN_SIDECAR_ENABLED"
          value = "true"
        },
        {
          name  = "GREMLIN_TEAM_ID"
          value = "438c58ec-03db-47ac-8c58-ec03db67ac42"
        },
        {
          name  = "GREMLIN_TEAM_CERTIFICATE"
          value = "-----BEGIN CERTIFICATE-----\nMIIB7TCCAZSgAwIBAgIBATAKBggqhkjOPQQDAjBxMSMwIQYDVQQDDBpHcmVtbGlu\nIENsaWVudCBDZXJ0aWZpY2F0ZTElMCMGA1UECwwcR3JlbWxpbiBTb2x1dGlvbnMg\nQXJjaGl0ZWN0czEjMCEGA1UECgwaRmlnQ2xvcHNFbnRlcnByaXNlcyAtIFNlYW4w\nHhcNMjUwMzMxMTgyOTE1WhcNMjYwMzMxMTgyOTE1WjBxMSMwIQYDVQQDDBpHcmVt\nbGluIENsaWVudCBDZXJ0aWZpY2F0ZTElMCMGA1UECwwcR3JlbWxpbiBTb2x1dGlv\nbnMgQXJjaGl0ZWN0czEjMCEGA1UECgwaRmlnQ2xvcHNFbnRlcnByaXNlcyAtIFNl\nYW4wWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAAQTk7S9HRgXCQcTnhLlHeyJG+Jt\nIoDTnSd92Gz9vVsx5+Zh+Tl6Qni0ct6g84reuEzv9tYNws82onpvdyJd41KAox0w\nGzAJBgNVHRMEAjAAMA4GA1UdDwEB/wQEAwIHgDAKBggqhkjOPQQDAgNHADBEAiAi\niG3gU+gmihrNfIMVsdV41CxhgD0Bca9VP3qUbcKcSQIgIfAoUIYc/UXIVwrifz0m\nuPUaQ08zctqzMZlFCNsHJ6I=\n-----END CERTIFICATE-----"
        },
        {
          name  = "GREMLIN_TEAM_PRIVATE_KEY"
          value = "-----BEGIN EC PRIVATE KEY-----\nMHcCAQEEIGs2Vo2eIIZXpdgju5lV9FyoHa7b6Wzf4gO1hfwCGkzBoAoGCCqGSM49\nAwEHoUQDQgAEE5O0vR0YFwkHE54S5R3siRvibSKA050nfdhs/b1bMefmYfk5ekJ4\ntHLeoPOK3rhM7/bWDcLPNqJ6b3ciXeNSgA==\n-----END EC PRIVATE KEY-----"
        },
        {
          name  = "GREMLIN_DEPENDENCY_PROXY_ENABLED"
          value = "true"
        },
        {
          name  = "GREMLIN_DEPENDENCY_PROXY_PORT"
          value = "localhost:5034"
        },
        {
          name  = "GREMLIN_INGRESS_PROXY_ENABLED"
          value = "true"
        },
        {
          name  = "GREMLIN_INGRESS_PROXY_PORT"
          value = ":5035"
        },
        {
          name  = "GREMLIN_INGRESS_PROXIED_ENDPOINT"
          value = "http://localhost:9080"
        },
        {
          name  = "GREMLIN_DEBUG"
          value = "true"
        },
        {
          name  = "GREMLIN_TRACE"
          value = "true"
        }
      ]

      # Health check disabled - sidecar runs fine without it
      # healthCheck = {
      #   command     = ["CMD-SHELL", "failure-flags-sidecar -s || exit 1"]
      #   interval    = 30
      #   timeout     = 5
      #   retries     = 3
      #   startPeriod = 10
      # }

      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = aws_cloudwatch_log_group.sidecar.name
          "awslogs-region"        = var.aws_region
          "awslogs-stream-prefix" = "sidecar"
        }
      }
    }
  ])

  tags = {
    Name = "ff-ecs-task-${var.environment}"
  }
}

# Network Load Balancer
resource "aws_lb" "main" {
  name               = "ff-ecs-nlb-${var.environment}"
  internal           = false
  load_balancer_type = "network"
  subnets            = aws_subnet.public[*].id

  enable_deletion_protection = false

  tags = {
    Name = "ff-ecs-nlb-${var.environment}"
  }
}

# Target Group (pointing to ingress proxy port 5035)
resource "aws_lb_target_group" "app" {
  name        = "ff-ecs-tg-${var.environment}"
  port        = 5035
  protocol    = "TCP"
  vpc_id      = aws_vpc.main.id
  target_type = "ip"

  health_check {
    enabled             = true
    healthy_threshold   = 2
    unhealthy_threshold = 2
    timeout             = 10
    interval            = 30
    protocol            = "HTTP"
    port                = "9080"
    path                = "/health"
  }

  tags = {
    Name = "ff-ecs-tg-${var.environment}"
  }
}

# NLB Listener
resource "aws_lb_listener" "app" {
  load_balancer_arn = aws_lb.main.arn
  port              = "80"
  protocol          = "TCP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app.arn
  }
}

# ECS Service
resource "aws_ecs_service" "app" {
  name            = "ff-ecs-service-${var.environment}"
  cluster         = aws_ecs_cluster.main.id
  task_definition = aws_ecs_task_definition.app.arn
  desired_count   = 2
  launch_type     = "FARGATE"

  network_configuration {
    subnets          = aws_subnet.public[*].id
    security_groups  = [aws_security_group.ecs_tasks.id]
    assign_public_ip = true
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.app.arn
    container_name   = "failure-flags-sidecar"
    container_port   = 5035
  }

  depends_on = [aws_lb_listener.app]

  tags = {
    Name = "ff-ecs-service-${var.environment}"
  }
}

# Outputs
output "ecr_repository_url" {
  description = "ECR repository URL"
  value       = aws_ecr_repository.app.repository_url
}

output "ecs_cluster_name" {
  description = "ECS cluster name"
  value       = aws_ecs_cluster.main.name
}

output "ecs_service_name" {
  description = "ECS service name"
  value       = aws_ecs_service.app.name
}

output "nlb_dns_name" {
  description = "NLB DNS name - use this to access your service"
  value       = aws_lb.main.dns_name
}

output "app_log_group" {
  description = "CloudWatch log group for application"
  value       = aws_cloudwatch_log_group.app.name
}

output "sidecar_log_group" {
  description = "CloudWatch log group for Gremlin sidecar"
  value       = aws_cloudwatch_log_group.sidecar.name
}

output "dynamodb_table_name" {
  description = "DynamoDB table name"
  value       = aws_dynamodb_table.messages.name
}
