data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

# The zones of the region that every account has: Local Zones, which are opted in to, are left out.
data "aws_availability_zones" "available" {
  state = "available"

  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

# The addresses of Amazon S3 in the Region, which a route to a gateway endpoint leads to.
data "aws_ec2_managed_prefix_list" "s3" {
  region = local.region
  name   = "com.amazonaws.${local.region}.s3"
}

locals {
  region = lookup(var.regions, var.loc, "eu-west-2")

  vpc_name         = "vpc-${var.short}-${var.loc}-${terraform.workspace}-002"
  route_table_name = "rt-${var.short}-${var.loc}-${terraform.workspace}-002"

  # AWS refuses a name that begins sg-, so this one begins secgrp-.
  group_name = "secgrp-${var.short}-${var.loc}-${terraform.workspace}-endpoints"

  # The tasks that may use the endpoints of the preset, and the group of those endpoints.
  tasks_group_name          = "secgrp-${var.short}-${var.loc}-${terraform.workspace}-tasks"
  tasks_endpoint_group_name = "secgrp-${var.short}-${var.loc}-${terraform.workspace}-tasks-endpoints"

  # What every endpoint here has in common.
  endpoint = {
    vpc_id             = module.vpc.ids[local.vpc_name]
    subnet_ids         = module.vpc.subnet_ids_by_vpc[local.vpc_name]
    security_group_ids = [module.security_group.ids[local.group_name]]
  }

  # This account's identities reach this account's resources, and of the rest only the documents and
  # parameters that AWS publishes for everybody, whose ARNs have no account in them.
  ssm_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "ThisAccountToItsOwnResources"
        Effect    = "Allow"
        Principal = "*"
        Action    = "*"
        Resource  = "*"
        Condition = {
          StringEquals = {
            "aws:PrincipalAccount" = data.aws_caller_identity.current.account_id
            "aws:ResourceAccount"  = data.aws_caller_identity.current.account_id
          }
        }
      },
      {
        Sid       = "ThisAccountToWhatAwsPublishes"
        Effect    = "Allow"
        Principal = "*"
        Action    = ["ssm:Describe*", "ssm:Get*", "ssm:List*", "ssm:SendCommand", "ssm:StartSession"]
        Resource = [
          "arn:${data.aws_partition.current.partition}:ssm:*::document/*",
          "arn:${data.aws_partition.current.partition}:ssm:*::parameter/aws/*",
        ]
        Condition = {
          StringEquals = { "aws:PrincipalAccount" = data.aws_caller_identity.current.account_id }
        }
      },
    ]
  })
}

module "tags" {
  source  = "libre-devops/tags/aws"
  version = "~> 6.0"

  environment = "prd"
  cost_centre = "1888/67"
  owner       = "platform@example.com"

  deployed_branch = var.deployed_branch
  deployed_repo   = var.deployed_repo

  additional_tags = {
    Application = "terraform-aws-vpc-endpoint"
    ManagedBy   = "Terraform"
  }
}

# Two subnets in two zones with no way out: no internet gateway and no NAT gateway.
module "vpc" {
  source  = "libre-devops/vpc/aws"
  version = "~> 6.2"

  region = local.region
  tags   = module.tags.tags

  vpcs = {
    (local.vpc_name) = {
      cidr_block = var.cidr_block

      subnets = {
        "private-a" = { cidr_block = cidrsubnet(var.cidr_block, 8, 0), availability_zone = data.aws_availability_zones.available.names[0] }
        "private-b" = { cidr_block = cidrsubnet(var.cidr_block, 8, 1), availability_zone = data.aws_availability_zones.available.names[1] }
      }
    }
  }
}

# The route table of the subnets. The gateway endpoint for S3 writes its route into it.
module "route_table" {
  source  = "libre-devops/route-table/aws"
  version = "~> 6.0"

  region = local.region
  tags   = module.tags.tags

  route_tables = {
    (local.route_table_name) = {
      vpc_id              = module.vpc.ids[local.vpc_name]
      subnet_associations = module.vpc.subnet_ids
    }
  }
}

module "security_group" {
  source  = "libre-devops/security-group/aws"
  version = "~> 6.0"

  region = local.region
  tags   = module.tags.tags

  security_groups = {
    (local.group_name) = {
      vpc_id      = module.vpc.ids[local.vpc_name]
      description = "HTTPS to the VPC endpoints"

      ingress = {
        https = { cidr_ipv4 = module.vpc.cidr_blocks[local.vpc_name], port = 443, description = "HTTPS from the VPC" }
      }
    }

    # Narrower than the VPC: only what is in the group of the tasks gets to these endpoints.
    (local.tasks_endpoint_group_name) = {
      vpc_id      = module.vpc.ids[local.vpc_name]
      description = "HTTPS to the VPC endpoints of the tasks"

      ingress = {
        https = { security_group = local.tasks_group_name, port = 443, description = "HTTPS from the tasks" }
      }
    }

    # What a task takes: HTTPS out to its endpoints, and to Amazon S3 through the gateway endpoint.
    (local.tasks_group_name) = {
      vpc_id      = module.vpc.ids[local.vpc_name]
      description = "Tasks with no way to the internet"

      egress = {
        endpoints = { security_group = local.tasks_endpoint_group_name, port = 443, description = "HTTPS to the VPC endpoints" }
        s3        = { prefix_list_id = data.aws_ec2_managed_prefix_list.s3.id, port = 443, description = "HTTPS to Amazon S3, for the layers of an image" }
      }
    }
  }
}

# Complete call: single endpoints with settings of their own, which are what Session Manager needs to reach
# an instance in a VPC with no way out, and beside them a preset for the tasks.
module "vpc_endpoint" {
  source = "../../"

  region = local.region
  tags   = module.tags.tags

  vpc_endpoints = {
    # The Systems Manager API, with a policy of its own.
    "vpce-${var.short}-${var.loc}-${terraform.workspace}-002-ssm" = merge(local.endpoint, {
      service = "ssm"
      policy  = local.ssm_policy
    })

    # The channel a session runs through.
    "vpce-${var.short}-${var.loc}-${terraform.workspace}-002-ssmmessages" = merge(local.endpoint, {
      service         = "ssmmessages"
      ip_address_type = "ipv4"
      dns_options     = { dns_record_ip_type = "ipv4" }
      tags            = { Purpose = "Sessions" }
    })

    # Only for SSM Agent older than 3.3.40.0. Newer ones use ssmmessages for this too, so leave it out
    # when every instance has one.
    "vpce-${var.short}-${var.loc}-${terraform.workspace}-002-ec2messages" = merge(local.endpoint, {
      service  = "ec2messages"
      timeouts = { create = "15m" }
    })
  }

  # What a Fargate task needs to pull its image from Amazon ECR and write its log.
  presets = {
    tasks = {
      vpc_id             = module.vpc.ids[local.vpc_name]
      subnet_ids         = local.endpoint.subnet_ids
      security_group_ids = [module.security_group.ids[local.tasks_endpoint_group_name]]
      services           = ["ecs-fargate"]
      route_table_ids    = [module.route_table.ids[local.route_table_name]]
      tags               = { Purpose = "Tasks" }
    }
  }
}
