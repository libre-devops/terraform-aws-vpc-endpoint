# Plan-time tests of the presets: the endpoints a workload needs, as one entry. The aws provider is
# mocked, so no credentials and no cloud calls are needed.

mock_provider "aws" {
  mock_data "aws_region" {
    defaults = {
      region = "eu-west-2"
    }
  }

  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "111122223333"
    }
  }

  mock_data "aws_partition" {
    defaults = {
      partition = "aws"
    }
  }

  mock_data "aws_vpc_endpoint_service" {
    defaults = {
      vpc_endpoint_policy_supported = true
    }
  }

  # The document itself is made by the provider, so the tests look at what it is made from.
  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Statement\":[]}"
    }
  }
}

variables {
  presets = {
    workloads = {
      vpc_id             = "vpc-0123456789abcdef0"
      subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
      security_group_ids = ["sg-0123456789abcdef0"]
      services           = ["session-manager"]
    }
  }
}

# The easy call: a VPC, its subnets, a security group and the name of a preset.
run "session_manager_is_one_entry" {
  command = plan

  assert {
    condition     = toset(keys(aws_vpc_endpoint.this)) == toset(["workloads/ssm", "workloads/ssmmessages"])
    error_message = "session-manager should make the endpoints for ssm and ssmmessages."
  }

  assert {
    condition     = aws_vpc_endpoint.this["workloads/ssm"].service_name == "com.amazonaws.eu-west-2.ssm" && aws_vpc_endpoint.this["workloads/ssmmessages"].service_name == "com.amazonaws.eu-west-2.ssmmessages"
    error_message = "Each endpoint should have the full name of its service."
  }

  assert {
    condition     = alltrue([for endpoint in values(aws_vpc_endpoint.this) : endpoint.vpc_endpoint_type == "Interface" && endpoint.private_dns_enabled && endpoint.vpc_id == "vpc-0123456789abcdef0" && endpoint.subnet_ids == toset(["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"])])
    error_message = "Every endpoint should be an interface endpoint with private DNS, in the VPC and subnets of the preset."
  }

  assert {
    condition     = alltrue([for endpoint in values(aws_vpc_endpoint.this) : endpoint.policy == data.aws_iam_policy_document.scope["account"].json]) && toset(keys(data.aws_iam_policy_document.scope)) == toset(["account"])
    error_message = "Every endpoint should have the policy of the account scope."
  }

  assert {
    condition     = alltrue([for endpoint in values(aws_vpc_endpoint.this) : endpoint.security_group_ids == toset(["sg-0123456789abcdef0"])])
    error_message = "Every endpoint of the set should have the security group of the preset."
  }

  assert {
    condition     = aws_vpc_endpoint.this["workloads/ssm"].tags == tomap({ Name = "workloads/ssm" })
    error_message = "The Name tag should be the label and the service."
  }

  assert {
    condition     = output.preset_endpoint_counts == { workloads = { interface = 2, gateway = 0, billed = 4 } }
    error_message = "Two endpoints in two zones should be counted as two, and billed as four."
  }

  assert {
    condition     = toset(keys(output.dns_names)) == toset(["workloads/ssm", "workloads/ssmmessages"])
    error_message = "The outputs should have the endpoints by label and service."
  }
}

run "ecs_fargate_has_the_gateway_endpoint_for_s3" {
  command = plan

  variables {
    presets = {
      tasks = {
        vpc_id             = "vpc-0123456789abcdef0"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        route_table_ids    = ["rtb-0123456789abcdef0"]
        services           = ["ecs-fargate"]
      }
    }
  }

  assert {
    condition     = toset(keys(aws_vpc_endpoint.this)) == toset(["tasks/ecr.api", "tasks/ecr.dkr", "tasks/logs", "tasks/s3"])
    error_message = "ecs-fargate should make the endpoints for ecr.api, ecr.dkr, logs and s3."
  }

  assert {
    condition     = aws_vpc_endpoint.this["tasks/s3"].vpc_endpoint_type == "Gateway" && aws_vpc_endpoint.this["tasks/s3"].route_table_ids == toset(["rtb-0123456789abcdef0"]) && aws_vpc_endpoint.this["tasks/s3"].private_dns_enabled == false
    error_message = "The endpoint for s3 should be a gateway endpoint on the route tables of the preset."
  }

  assert {
    condition     = data.aws_vpc_endpoint_service.this["tasks/s3"].service_type == "Gateway" && data.aws_vpc_endpoint_service.this["tasks/ecr.dkr"].service_type == "Interface"
    error_message = "The lookup should ask for the type of each endpoint."
  }

  assert {
    condition     = output.preset_endpoint_counts == { tasks = { interface = 3, gateway = 1, billed = 6 } }
    error_message = "A gateway endpoint has no charge, so it should be counted apart."
  }
}

# The layers are in a bucket of AWS's own, behind an address that Amazon ECR signed.
run "image_layers_get_through_the_endpoint_for_s3" {
  command = plan

  variables {
    region = "eu-west-1"
    presets = {
      tasks = {
        vpc_id             = "vpc-0123456789abcdef0"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        route_table_ids    = ["rtb-0123456789abcdef0"]
        services           = ["ecs-fargate"]
      }
    }
  }

  override_data {
    target = data.aws_iam_policy_document.image_layers
    values = { json = "{\"Statement\":[{\"Sid\":\"ImageLayers\"}]}" }
  }

  assert {
    condition     = strcontains(aws_vpc_endpoint.this["tasks/s3"].policy, "ImageLayers") && !strcontains(aws_vpc_endpoint.this["tasks/ecr.api"].policy, "ImageLayers")
    error_message = "Only the endpoint for s3 should have the statement for the image layers."
  }

  assert {
    condition     = data.aws_iam_policy_document.image_layers["account"].source_policy_documents == tolist([data.aws_iam_policy_document.scope["account"].json])
    error_message = "The statement should be added to those of the scope."
  }

  assert {
    condition     = one(data.aws_iam_policy_document.image_layers["account"].statement).actions == toset(["s3:GetObject"]) && one(data.aws_iam_policy_document.image_layers["account"].statement).resources == toset(["arn:aws:s3:::prod-eu-west-1-starport-layer-bucket/*"])
    error_message = "The statement should allow reading the layers of the endpoint's own Region, and nothing else."
  }
}

run "without_the_gateway_endpoint" {
  command = plan

  variables {
    presets = {
      tasks = {
        vpc_id                   = "vpc-0123456789abcdef0"
        subnet_ids               = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids       = ["sg-0123456789abcdef0"]
        create_gateway_endpoints = false
        services                 = ["ecs-fargate"]
      }
    }
  }

  assert {
    condition     = toset(keys(aws_vpc_endpoint.this)) == toset(["tasks/ecr.api", "tasks/ecr.dkr", "tasks/logs"]) && length(data.aws_iam_policy_document.image_layers) == 0
    error_message = "create_gateway_endpoints = false should leave the endpoint for s3 out."
  }
}

run "every_other_preset" {
  command = plan

  variables {
    presets = {
      exec       = { vpc_id = "vpc-0123456789abcdef0", subnet_ids = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"], security_group_ids = ["sg-0123456789abcdef0"], services = ["ecs-exec"] }
      secrets    = { vpc_id = "vpc-0123456789abcdef0", subnet_ids = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"], security_group_ids = ["sg-0123456789abcdef0"], services = ["secrets-manager"] }
      parameters = { vpc_id = "vpc-0123456789abcdef0", subnet_ids = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"], security_group_ids = ["sg-0123456789abcdef0"], services = ["ssm-parameters"] }
      keys       = { vpc_id = "vpc-0123456789abcdef0", subnet_ids = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"], security_group_ids = ["sg-0123456789abcdef0"], services = ["kms"] }
      tokens     = { vpc_id = "vpc-0123456789abcdef0", subnet_ids = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"], security_group_ids = ["sg-0123456789abcdef0"], services = ["sts"] }
      functions  = { vpc_id = "vpc-0123456789abcdef0", subnet_ids = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"], security_group_ids = ["sg-0123456789abcdef0"], services = ["lambda-invoke"] }
      logs       = { vpc_id = "vpc-0123456789abcdef0", subnet_ids = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"], security_group_ids = ["sg-0123456789abcdef0"], services = ["cloudwatch-logs"] }
    }
  }

  assert {
    condition     = toset(keys(aws_vpc_endpoint.this)) == toset(["exec/ssmmessages", "secrets/secretsmanager", "parameters/ssm", "keys/kms", "tokens/sts", "functions/lambda", "logs/logs"])
    error_message = "Each of these presets should make one endpoint, for its own service."
  }
}

run "a_service_in_two_presets_is_made_once" {
  command = plan

  variables {
    presets = {
      workloads = {
        vpc_id             = "vpc-0123456789abcdef0"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        route_table_ids    = ["rtb-0123456789abcdef0"]
        services           = ["session-manager", "ecs-fargate", "ecs-exec", "ssm-parameters", "cloudwatch-logs"]
      }
    }
  }

  assert {
    condition     = toset(keys(aws_vpc_endpoint.this)) == toset(["workloads/ssm", "workloads/ssmmessages", "workloads/ecr.api", "workloads/ecr.dkr", "workloads/logs", "workloads/s3"]) && output.preset_endpoint_counts.workloads.interface == 5
    error_message = "ssm, ssmmessages and logs should be made once each."
  }
}

run "settings_of_a_preset_pass_through" {
  command = plan

  variables {
    organization_id = "o-exampleorgid"
    tags            = { Environment = "tst" }
    presets = {
      workloads = {
        vpc_id             = "vpc-0123456789abcdef0"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        services           = ["session-manager"]
        ip_address_type    = "ipv4"
        policy_scope       = "organization"
        policies           = { ssm = "{\"Statement\":[{\"Sid\":\"Own\"}]}" }
        tags               = { Purpose = "Sessions" }
        timeouts           = { create = "15m" }
      }
    }
  }

  assert {
    condition     = strcontains(aws_vpc_endpoint.this["workloads/ssm"].policy, "Own") && aws_vpc_endpoint.this["workloads/ssmmessages"].policy == data.aws_iam_policy_document.scope["organization"].json
    error_message = "A policy of your own should be for its one endpoint, and the scope for the rest."
  }

  assert {
    condition     = alltrue([for endpoint in values(aws_vpc_endpoint.this) : endpoint.ip_address_type == "ipv4" && endpoint.timeouts.create == "15m" && endpoint.tags["Purpose"] == "Sessions" && endpoint.tags["Environment"] == "tst"])
    error_message = "The settings of a preset should be those of each endpoint."
  }
}

run "a_preset_beside_single_endpoints" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-sqs" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service            = "sqs"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
      }
    }
  }

  assert {
    condition     = toset(keys(aws_vpc_endpoint.this)) == toset(["vpce-ldo-euw2-tst-sqs", "workloads/ssm", "workloads/ssmmessages"])
    error_message = "Single endpoints and presets should be made side by side."
  }
}

# The same service in another VPC is no conflict.
run "one_preset_for_each_of_two_vpcs" {
  command = plan

  variables {
    presets = {
      first  = { vpc_id = "vpc-0123456789abcdef0", subnet_ids = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"], security_group_ids = ["sg-0123456789abcdef0"], services = ["sts"] }
      second = { vpc_id = "vpc-0123456789abcdef1", subnet_ids = ["subnet-0123456789abcdef2", "subnet-0123456789abcdef3"], security_group_ids = ["sg-0123456789abcdef0"], services = ["sts"] }
    }
  }

  assert {
    condition     = length(aws_vpc_endpoint.this) == 2
    error_message = "Each VPC should have its own endpoint."
  }
}

run "warns_when_a_preset_has_one_subnet" {
  command = plan

  variables {
    presets = {
      workloads = { vpc_id = "vpc-0123456789abcdef0", subnet_ids = ["subnet-0123456789abcdef0"], security_group_ids = ["sg-0123456789abcdef0"], services = ["sts"] }
    }
  }

  expect_failures = [check.interface_endpoints_span_two_zones]
}

run "warns_when_a_preset_has_full_access" {
  command = plan

  variables {
    presets = {
      workloads = {
        vpc_id             = "vpc-0123456789abcdef0"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        services           = ["sts"]
        policy_scope       = "full_access"
      }
    }
  }

  expect_failures = [check.endpoints_have_policies]
}

run "warns_when_a_preset_has_private_dns_off" {
  command = plan

  variables {
    presets = {
      workloads = {
        vpc_id              = "vpc-0123456789abcdef0"
        subnet_ids          = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids  = ["sg-0123456789abcdef0"]
        services            = ["sts"]
        private_dns_enabled = false
      }
    }
  }

  expect_failures = [check.private_dns_is_on]
}

run "refuses_a_label_with_a_slash" {
  command = plan

  variables {
    presets = {
      "workloads/a" = {
        vpc_id             = "vpc-0123456789abcdef0"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        services           = ["session-manager"]
      }
    }
  }

  expect_failures = [var.presets]
}

run "refuses_an_endpoint_named_like_one_of_a_preset" {
  command = plan

  variables {
    vpc_endpoints = {
      "workloads/sqs" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service            = "sqs"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
      }
    }
    presets = {
      workloads = {
        vpc_id             = "vpc-0123456789abcdef0"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        services           = ["session-manager"]
      }
    }
  }

  expect_failures = [var.presets]
}

run "refuses_a_malformed_vpc_id" {
  command = plan

  variables {
    presets = {
      workloads = {
        vpc_id             = "vpc-ldo-euw2-tst-001"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        services           = ["session-manager"]
      }
    }
  }

  expect_failures = [var.presets]
}

run "refuses_a_preset_without_a_subnet" {
  command = plan

  variables {
    presets = {
      workloads = {
        vpc_id             = "vpc-0123456789abcdef0"
        subnet_ids         = []
        security_group_ids = ["sg-0123456789abcdef0"]
        services           = ["session-manager"]
      }
    }
  }

  expect_failures = [var.presets]
}

run "refuses_a_malformed_subnet_id" {
  command = plan

  variables {
    presets = {
      workloads = {
        vpc_id             = "vpc-0123456789abcdef0"
        subnet_ids         = ["private-a"]
        security_group_ids = ["sg-0123456789abcdef0"]
        services           = ["session-manager"]
      }
    }
  }

  expect_failures = [var.presets]
}

run "refuses_an_unknown_preset" {
  command = plan

  variables {
    presets = {
      workloads = {
        vpc_id             = "vpc-0123456789abcdef0"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        services           = ["session-manager", "ec2messages"]
      }
    }
  }

  expect_failures = [var.presets]
}

run "refuses_a_preset_without_services" {
  command = plan

  variables {
    presets = {
      workloads = {
        vpc_id             = "vpc-0123456789abcdef0"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        services           = []
      }
    }
  }

  expect_failures = [var.presets]
}

run "refuses_ecs_fargate_without_route_tables" {
  command = plan

  variables {
    presets = {
      workloads = {
        vpc_id             = "vpc-0123456789abcdef0"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        services           = ["ecs-fargate"]
      }
    }
  }

  expect_failures = [var.presets]
}

run "refuses_route_tables_that_nothing_takes" {
  command = plan

  variables {
    presets = {
      workloads = {
        vpc_id             = "vpc-0123456789abcdef0"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        services           = ["session-manager"]
        route_table_ids    = ["rtb-0123456789abcdef0"]
      }
    }
  }

  expect_failures = [var.presets]
}

run "refuses_a_malformed_route_table_id" {
  command = plan

  variables {
    presets = {
      workloads = {
        vpc_id             = "vpc-0123456789abcdef0"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        services           = ["ecs-fargate"]
        route_table_ids    = ["private"]
      }
    }
  }

  expect_failures = [var.presets]
}

run "refuses_a_preset_without_a_security_group" {
  command = plan

  variables {
    presets = {
      workloads = {
        vpc_id             = "vpc-0123456789abcdef0"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = []
        services           = ["session-manager"]
      }
    }
  }

  expect_failures = [var.presets]
}

run "refuses_a_malformed_security_group_id" {
  command = plan

  variables {
    presets = {
      workloads = {
        vpc_id             = "vpc-0123456789abcdef0"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["secgrp-ldo-euw2-tst-001"]
        services           = ["session-manager"]
      }
    }
  }

  expect_failures = [var.presets]
}

run "refuses_an_unknown_policy_scope" {
  command = plan

  variables {
    presets = {
      workloads = {
        vpc_id             = "vpc-0123456789abcdef0"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        services           = ["session-manager"]
        policy_scope       = "everyone"
      }
    }
  }

  expect_failures = [var.presets]
}

run "refuses_the_organization_scope_without_an_organization_id" {
  command = plan

  variables {
    presets = {
      workloads = {
        vpc_id             = "vpc-0123456789abcdef0"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        services           = ["session-manager"]
        policy_scope       = "organization"
      }
    }
  }

  expect_failures = [var.presets]
}

run "refuses_a_policy_for_a_service_it_has_no_endpoint_for" {
  command = plan

  variables {
    presets = {
      workloads = {
        vpc_id             = "vpc-0123456789abcdef0"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        services           = ["session-manager"]
        policies           = { kms = "{}" }
      }
    }
  }

  expect_failures = [var.presets]
}

run "refuses_a_policy_that_is_not_json" {
  command = plan

  variables {
    presets = {
      workloads = {
        vpc_id             = "vpc-0123456789abcdef0"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        services           = ["session-manager"]
        policies           = { ssm = "full_access" }
      }
    }
  }

  expect_failures = [var.presets]
}

# Private DNS gives the service's name to one endpoint in a VPC.
run "refuses_the_same_service_twice_in_one_vpc" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service            = "ssm"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
      }
    }
    presets = {
      workloads = {
        vpc_id             = "vpc-0123456789abcdef0"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        services           = ["session-manager"]
      }
    }
  }

  expect_failures = [var.presets]
}
