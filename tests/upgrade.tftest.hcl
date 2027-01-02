# A call written for 6.0.0 makes the endpoints it made there, with the same arguments and nothing beside
# them, and a preset that is added later changes none of them. The aws provider is mocked, so no
# credentials and no cloud calls are needed.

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
  tags = { Environment = "tst" }

  vpc_endpoints = {
    "vpce-ldo-euw2-tst-ssm" = {
      vpc_id             = "vpc-0123456789abcdef0"
      service            = "ssm"
      subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
      security_group_ids = ["sg-0123456789abcdef0"]
    }
    "vpce-ldo-euw2-tst-s3" = {
      vpc_id            = "vpc-0123456789abcdef0"
      service           = "s3"
      vpc_endpoint_type = "Gateway"
      route_table_ids   = ["rtb-0123456789abcdef0"]
    }
  }
}

run "a_call_written_for_6_0_0" {
  command = apply

  assert {
    condition     = toset(keys(aws_vpc_endpoint.this)) == toset(["vpce-ldo-euw2-tst-ssm", "vpce-ldo-euw2-tst-s3"]) && length(data.aws_iam_policy_document.image_layers) == 0 && length(output.preset_endpoint_counts) == 0
    error_message = "The call should make its own endpoints and nothing else."
  }

  assert {
    condition = (
      aws_vpc_endpoint.this["vpce-ldo-euw2-tst-ssm"].vpc_id == "vpc-0123456789abcdef0" &&
      aws_vpc_endpoint.this["vpce-ldo-euw2-tst-ssm"].vpc_endpoint_type == "Interface" &&
      aws_vpc_endpoint.this["vpce-ldo-euw2-tst-ssm"].service_name == "com.amazonaws.eu-west-2.ssm" &&
      aws_vpc_endpoint.this["vpce-ldo-euw2-tst-ssm"].subnet_ids == toset(["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]) &&
      aws_vpc_endpoint.this["vpce-ldo-euw2-tst-ssm"].security_group_ids == toset(["sg-0123456789abcdef0"]) &&
      aws_vpc_endpoint.this["vpce-ldo-euw2-tst-ssm"].private_dns_enabled == true &&
      aws_vpc_endpoint.this["vpce-ldo-euw2-tst-ssm"].policy == data.aws_iam_policy_document.scope["account"].json &&
      aws_vpc_endpoint.this["vpce-ldo-euw2-tst-ssm"].tags == tomap({ Environment = "tst", Name = "vpce-ldo-euw2-tst-ssm" })
    )
    error_message = "The interface endpoint should have the arguments it had in 6.0.0, its security group included."
  }

  assert {
    condition = (
      aws_vpc_endpoint.this["vpce-ldo-euw2-tst-s3"].vpc_endpoint_type == "Gateway" &&
      aws_vpc_endpoint.this["vpce-ldo-euw2-tst-s3"].service_name == "com.amazonaws.eu-west-2.s3" &&
      aws_vpc_endpoint.this["vpce-ldo-euw2-tst-s3"].route_table_ids == toset(["rtb-0123456789abcdef0"]) &&
      aws_vpc_endpoint.this["vpce-ldo-euw2-tst-s3"].private_dns_enabled == false &&
      aws_vpc_endpoint.this["vpce-ldo-euw2-tst-s3"].policy == data.aws_iam_policy_document.scope["account"].json &&
      aws_vpc_endpoint.this["vpce-ldo-euw2-tst-s3"].tags == tomap({ Environment = "tst", Name = "vpce-ldo-euw2-tst-s3" })
    )
    error_message = "The gateway endpoint should have the arguments and the policy it had in 6.0.0."
  }
}

# Every attribute is compared, the ones only AWS knows included, so a change or a replacement fails here.
run "a_preset_beside_it_changes_nothing" {
  command = plan

  variables {
    presets = {
      workloads = {
        vpc_id             = "vpc-0123456789abcdef0"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        services           = ["secrets-manager"]
      }
    }
  }

  assert {
    condition = alltrue([
      for name, endpoint in run.a_call_written_for_6_0_0.vpc_endpoints : jsonencode(aws_vpc_endpoint.this[name]) == jsonencode(endpoint)
    ])
    error_message = "The endpoints that were there should be planned with no change."
  }

  assert {
    condition     = toset(keys(aws_vpc_endpoint.this)) == toset(["vpce-ldo-euw2-tst-ssm", "vpce-ldo-euw2-tst-s3", "workloads/secretsmanager"])
    error_message = "The preset should be added beside them."
  }
}
