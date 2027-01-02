# The zones of the region that every account has: Local Zones, which are opted in to, are left out.
data "aws_availability_zones" "available" {
  state = "available"

  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

locals {
  region = lookup(var.regions, var.loc, "eu-west-2")

  vpc_name = "vpc-${var.short}-${var.loc}-${terraform.workspace}-001"

  # AWS refuses a name that begins sg-, so this one begins secgrp-.
  group_name = "secgrp-${var.short}-${var.loc}-${terraform.workspace}-001"
}

module "vpc" {
  source  = "libre-devops/vpc/aws"
  version = "~> 6.2"

  vpcs = {
    (local.vpc_name) = {
      cidr_block = var.cidr_block

      subnets = {
        "private-a" = { cidr_block = cidrsubnet(var.cidr_block, 8, 0), availability_zone = data.aws_availability_zones.available.names[0] }
      }
    }
  }
}

module "security_group" {
  source  = "libre-devops/security-group/aws"
  version = "~> 6.0"

  security_groups = {
    (local.group_name) = {
      vpc_id      = module.vpc.ids[local.vpc_name]
      description = "HTTPS to the VPC endpoints"

      ingress = {
        https = { cidr_ipv4 = module.vpc.cidr_blocks[local.vpc_name], port = 443, description = "HTTPS from the VPC" }
      }
    }
  }
}

# Minimal call: one interface endpoint in one subnet, on the service's normal name and for this account's
# credentials only. The environment comes from the Terraform workspace (terraform.workspace), not a
# variable.
module "vpc_endpoint" {
  source = "../../"

  vpc_endpoints = {
    "vpce-${var.short}-${var.loc}-${terraform.workspace}-ssm" = {
      vpc_id             = module.vpc.ids[local.vpc_name]
      service            = "ssm"
      subnet_ids         = [module.vpc.subnet_ids["${local.vpc_name}/private-a"]]
      security_group_ids = [module.security_group.ids[local.group_name]]
    }
  }
}
