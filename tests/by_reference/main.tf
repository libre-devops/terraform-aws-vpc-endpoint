# A caller of the module whose references are not known until apply: the VPC, the subnets, the security
# group, the route table and an endpoint service are made in the same run. The aws provider is declared
# here so that the mocked one is passed down.
terraform {
  required_version = ">= 1.17.0, < 2.0.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0.0, < 7.0.0"
    }
  }
}

resource "aws_vpc" "this" {
  cidr_block = "10.0.0.0/16"
}

resource "aws_subnet" "this" {
  for_each = { a = "10.0.0.0/24", b = "10.0.1.0/24" }

  vpc_id     = aws_vpc.this.id
  cidr_block = each.value
}

resource "aws_security_group" "this" {
  vpc_id      = aws_vpc.this.id
  description = "Takes HTTPS"
}

resource "aws_route_table" "this" {
  vpc_id = aws_vpc.this.id
}

resource "aws_vpc_endpoint_service" "this" {
  acceptance_required        = false
  network_load_balancer_arns = ["arn:aws:elasticloadbalancing:eu-west-2:111122223333:loadbalancer/net/nlb-ldo-euw2-tst-001/0123456789abcdef"]
}

module "vpc_endpoint" {
  source = "../../"

  vpc_endpoints = {
    "vpce-ldo-euw2-tst-ssm" = {
      vpc_id             = aws_vpc.this.id
      service            = "ssm"
      subnet_ids         = [for subnet in values(aws_subnet.this) : subnet.id]
      security_group_ids = [aws_security_group.this.id]
      policy             = jsonencode({ Statement = [{ Effect = "Allow", Principal = "*", Action = "*", Resource = "*", Condition = { StringEquals = { "aws:SourceVpc" = aws_vpc.this.id } } }] })
    }
    "vpce-ldo-euw2-tst-service" = {
      vpc_id             = aws_vpc.this.id
      service_name       = aws_vpc_endpoint_service.this.service_name
      subnet_ids         = [for subnet in values(aws_subnet.this) : subnet.id]
      security_group_ids = [aws_security_group.this.id]
    }
    "vpce-ldo-euw2-tst-s3" = {
      vpc_id            = aws_vpc.this.id
      service           = "s3"
      vpc_endpoint_type = "Gateway"
      route_table_ids   = [aws_route_table.this.id]
    }
  }

  presets = {
    workloads = {
      vpc_id             = aws_vpc.this.id
      subnet_ids         = [for subnet in values(aws_subnet.this) : subnet.id]
      security_group_ids = [aws_security_group.this.id]
      services           = ["ecs-fargate"]
      route_table_ids    = [aws_route_table.this.id]
    }
  }
}

output "ids" {
  description = "The module's ids output."
  value       = module.vpc_endpoint.ids
}

output "policies" {
  description = "The module's policies output."
  value       = module.vpc_endpoint.policies
}

output "preset_endpoint_counts" {
  description = "The module's preset_endpoint_counts output."
  value       = module.vpc_endpoint.preset_endpoint_counts
}

output "vpc_endpoints" {
  description = "The module's vpc_endpoints output."
  value       = module.vpc_endpoint.vpc_endpoints
}

output "vpc_id" {
  description = "Id of the VPC."
  value       = aws_vpc.this.id
}
