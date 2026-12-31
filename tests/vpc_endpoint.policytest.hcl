policytest {
  targets = ["vpc_endpoint.policy.hcl"]
}

# What the module builds when only the required inputs are given.
resource "aws_vpc_endpoint" "module_defaults" {
  attrs = {
    vpc_endpoint_type   = "Interface"
    service_name        = "com.amazonaws.eu-west-2.ssm"
    security_group_ids  = ["sg-0123456789abcdef0"]
    private_dns_enabled = true
    tags                = { Name = "vpce-ldo-euw2-prd-ssm" }
  }
}

# The module leaves private DNS off for these three.
resource "aws_vpc_endpoint" "another_providers_service" {
  attrs = {
    vpc_endpoint_type   = "Interface"
    service_name        = "com.amazonaws.vpce.eu-west-2.vpce-svc-0123456789abcdef0"
    security_group_ids  = ["sg-0123456789abcdef0"]
    private_dns_enabled = false
    tags                = { Name = "vpce-ldo-euw2-prd-partner" }
  }
}

resource "aws_vpc_endpoint" "gateway" {
  attrs = {
    vpc_endpoint_type   = "Gateway"
    service_name        = "com.amazonaws.eu-west-2.s3"
    security_group_ids  = []
    private_dns_enabled = false
    tags                = { Name = "vpce-ldo-euw2-prd-s3" }
  }
}

resource "aws_vpc_endpoint" "resource_configuration" {
  attrs = {
    vpc_endpoint_type   = "Resource"
    service_name        = null
    security_group_ids  = null
    private_dns_enabled = false
    tags                = { Name = "vpce-ldo-euw2-prd-database" }
  }
}

resource "aws_vpc_endpoint" "no_security_groups" {
  expect_failure = true
  attrs = {
    vpc_endpoint_type   = "Interface"
    service_name        = "com.amazonaws.eu-west-2.ssm"
    security_group_ids  = []
    private_dns_enabled = true
    tags                = { Name = "vpce-ldo-euw2-prd-ssm" }
  }
}

resource "aws_vpc_endpoint" "security_groups_null" {
  expect_failure = true
  attrs = {
    vpc_endpoint_type   = "Interface"
    service_name        = "com.amazonaws.eu-west-2.ssm"
    security_group_ids  = null
    private_dns_enabled = true
    tags                = { Name = "vpce-ldo-euw2-prd-ssm" }
  }
}

resource "aws_vpc_endpoint" "private_dns_off" {
  expect_failure = true
  attrs = {
    vpc_endpoint_type   = "Interface"
    service_name        = "com.amazonaws.eu-west-2.ssm"
    security_group_ids  = ["sg-0123456789abcdef0"]
    private_dns_enabled = false
    tags                = { Name = "vpce-ldo-euw2-prd-ssm" }
  }
}

resource "aws_vpc_endpoint" "private_dns_null" {
  expect_failure = true
  attrs = {
    vpc_endpoint_type   = "Interface"
    service_name        = "com.amazonaws.eu-west-2.ssm"
    security_group_ids  = ["sg-0123456789abcdef0"]
    private_dns_enabled = null
    tags                = { Name = "vpce-ldo-euw2-prd-ssm" }
  }
}

resource "aws_vpc_endpoint" "no_tags" {
  expect_failure = true
  attrs = {
    vpc_endpoint_type   = "Gateway"
    service_name        = "com.amazonaws.eu-west-2.s3"
    security_group_ids  = []
    private_dns_enabled = false
    tags                = null
  }
}

resource "aws_vpc_endpoint" "no_name_among_the_tags" {
  expect_failure = true
  attrs = {
    vpc_endpoint_type   = "Gateway"
    service_name        = "com.amazonaws.eu-west-2.s3"
    security_group_ids  = []
    private_dns_enabled = false
    tags                = { Environment = "prd" }
  }
}

resource "aws_vpc_endpoint" "empty_name" {
  expect_failure = true
  attrs = {
    vpc_endpoint_type   = "Gateway"
    service_name        = "com.amazonaws.eu-west-2.s3"
    security_group_ids  = []
    private_dns_enabled = false
    tags                = { Name = "" }
  }
}
