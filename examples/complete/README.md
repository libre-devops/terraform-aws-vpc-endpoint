<!--
  Header for the complete example README. Edit this file, then run `just docs`
  (or ./Sort-LdoTerraform.ps1 -IncludeExamples) to regenerate the section between the markers.
  The example's main.tf is embedded into the README automatically (see .terraform-docs.yml).
-->
<div align="center">
  <a href="https://libredevops.org">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://libredevops.org/assets/libre-devops-white.png">
      <img alt="Libre DevOps" src="https://libredevops.org/assets/libre-devops-black.png" width="200">
    </picture>
  </a>
</div>

# Complete example

**Billed while it exists:** each endpoint is charged
[by the hour for each subnet it is in](https://aws.amazon.com/privatelink/pricing/), which is six
interface endpoints in two subnets here. Nothing else in it is.

A VPC with no internet gateway and no NAT gateway, with single endpoints and a preset beside them. The
environment comes from the Terraform workspace (`terraform.workspace`), not a variable. Run it with
`just e2e complete`, which applies the stack then always destroys it.

The single endpoints are what Session Manager needs to reach an instance, each with settings of its own:

| Endpoint | Needed for |
|----------|------------|
| `ssm` | The Systems Manager API. |
| `ssmmessages` | The channel a session runs through. |
| `ec2messages` | [SSM Agent older than 3.3.40.0](https://docs.aws.amazon.com/systems-manager/latest/userguide/systems-manager-setting-up-messageAPIs.html). Newer ones use `ssmmessages`. Regions launched since 2024 do not have it. |

Some options of Session Manager take [more endpoints](https://docs.aws.amazon.com/systems-manager/latest/userguide/setup-create-vpc.html):
`kms` for sessions encrypted with AWS KMS, and `logs` or `s3` for session logs.

The `ssm` endpoint has a policy of its own. This account's identities reach this account's resources, and
of the rest only the documents and parameters that AWS publishes. The other two have the module's default,
which lets this account's identities through.

The preset `tasks` is what a Fargate task needs to pull its image from Amazon ECR and write its log:
`ecr.api`, `ecr.dkr`, `logs` and the gateway endpoint for `s3`, which writes its route into the route table of
the subnets. Three security groups show how narrow the path can be:

| Security group | In | Out |
|----------------|----|-----|
| `...-endpoints`, on the single endpoints | 443 from the VPC's range | Nothing |
| `...-tasks-endpoints`, on the endpoints of the preset | 443 from `...-tasks` | Nothing |
| `...-tasks`, for the tasks | Nothing | 443 to `...-tasks-endpoints`, and to the addresses of Amazon S3 |

[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)

<!-- BEGIN_TF_DOCS -->
## Example configuration

```hcl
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
```

## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.17.0, < 2.0.0 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 6.71.0, < 7.0.0 |

## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_aws"></a> [aws](#provider\_aws) | >= 6.71.0, < 7.0.0 |

## Modules

| Name | Source | Version |
| ---- | ------ | ------- |
| <a name="module_route_table"></a> [route\_table](#module\_route\_table) | libre-devops/route-table/aws | ~> 6.0 |
| <a name="module_security_group"></a> [security\_group](#module\_security\_group) | libre-devops/security-group/aws | ~> 6.0 |
| <a name="module_tags"></a> [tags](#module\_tags) | libre-devops/tags/aws | ~> 6.0 |
| <a name="module_vpc"></a> [vpc](#module\_vpc) | libre-devops/vpc/aws | ~> 6.2 |
| <a name="module_vpc_endpoint"></a> [vpc\_endpoint](#module\_vpc\_endpoint) | ../../ | n/a |

## Resources

| Name | Type |
| ---- | ---- |
| [aws_availability_zones.available](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/availability_zones) | data source |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |
| [aws_ec2_managed_prefix_list.s3](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/ec2_managed_prefix_list) | data source |
| [aws_partition.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/partition) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_cidr_block"></a> [cidr\_block](#input\_cidr\_block) | IPv4 range of the VPC. | `string` | `"10.0.0.0/16"` | no |
| <a name="input_deployed_branch"></a> [deployed\_branch](#input\_deployed\_branch) | Git branch the deployment came from. Auto-filled in CI from TF\_VAR\_deployed\_branch. | `string` | `""` | no |
| <a name="input_deployed_repo"></a> [deployed\_repo](#input\_deployed\_repo) | Repository URL the deployment came from. Auto-filled in CI from TF\_VAR\_deployed\_repo. | `string` | `""` | no |
| <a name="input_loc"></a> [loc](#input\_loc) | Outfix: short AWS region code used in resource names (for example euw2). | `string` | `"euw2"` | no |
| <a name="input_regions"></a> [regions](#input\_regions) | Map of short region codes to AWS region names. | `map(string)` | <pre>{<br/>  "eun1": "eu-north-1",<br/>  "euw1": "eu-west-1",<br/>  "euw2": "eu-west-2",<br/>  "use1": "us-east-1"<br/>}</pre> | no |
| <a name="input_short"></a> [short](#input\_short) | Infix: short product code used in resource names. | `string` | `"ldo"` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_dns_names"></a> [dns\_names](#output\_dns\_names) | Map of endpoint name to its regional DNS name. |
| <a name="output_ids"></a> [ids](#output\_ids) | Map of endpoint name to id. |
| <a name="output_network_interface_ids"></a> [network\_interface\_ids](#output\_network\_interface\_ids) | Map of endpoint name to the ids of its network interfaces, one for each subnet. |
| <a name="output_prefix_list_ids"></a> [prefix\_list\_ids](#output\_prefix\_list\_ids) | Map of gateway endpoint name to the id of its prefix list. |
| <a name="output_preset_endpoint_counts"></a> [preset\_endpoint\_counts](#output\_preset\_endpoint\_counts) | Map of preset label to how many endpoints it makes, and how many of the hourly price they are billed. |
| <a name="output_security_group_ids"></a> [security\_group\_ids](#output\_security\_group\_ids) | Map of security group name to id. The one that ends in tasks is for the tasks. |
| <a name="output_service_names"></a> [service\_names](#output\_service\_names) | Map of endpoint name to the full name of its service. |
<!-- END_TF_DOCS -->
