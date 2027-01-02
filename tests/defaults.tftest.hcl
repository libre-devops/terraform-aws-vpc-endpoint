# Plan-time tests for the module. The aws provider is mocked, so no credentials and no cloud calls
# are needed:
#   terraform init -backend=false && terraform test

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

  # Ids in the right format, for the endpoint that takes everything by reference.
  mock_resource "aws_vpc" {
    defaults = {
      id = "vpc-0123456789abcdef0"
    }
  }

  mock_resource "aws_subnet" {
    defaults = {
      id = "subnet-0123456789abcdef0"
    }
  }

  mock_resource "aws_security_group" {
    defaults = {
      id = "sg-0123456789abcdef0"
    }
  }

  mock_resource "aws_route_table" {
    defaults = {
      id = "rtb-0123456789abcdef0"
    }
  }

  mock_resource "aws_vpc_endpoint_service" {
    defaults = {
      service_name = "com.amazonaws.vpce.eu-west-2.vpce-svc-0123456789abcdef0"
    }
  }
}

variables {
  vpc_endpoints = {
    "vpce-ldo-euw2-tst-ssm" = {
      vpc_id             = "vpc-0123456789abcdef0"
      service            = "ssm"
      subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
      security_group_ids = ["sg-0123456789abcdef0"]
    }
  }
}

# What the module builds from the required inputs only.
run "secure_defaults" {
  command = plan

  assert {
    condition     = aws_vpc_endpoint.this["vpce-ldo-euw2-tst-ssm"].vpc_endpoint_type == "Interface"
    error_message = "An endpoint should be an interface endpoint unless told otherwise."
  }

  assert {
    condition     = aws_vpc_endpoint.this["vpce-ldo-euw2-tst-ssm"].service_name == "com.amazonaws.eu-west-2.ssm"
    error_message = "The short name should become the full name in the provider's Region."
  }

  assert {
    condition     = aws_vpc_endpoint.this["vpce-ldo-euw2-tst-ssm"].private_dns_enabled == true
    error_message = "Private DNS should be on for an interface endpoint to an AWS service."
  }

  assert {
    condition     = aws_vpc_endpoint.this["vpce-ldo-euw2-tst-ssm"].vpc_id == "vpc-0123456789abcdef0" && aws_vpc_endpoint.this["vpce-ldo-euw2-tst-ssm"].subnet_ids == toset(["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]) && aws_vpc_endpoint.this["vpce-ldo-euw2-tst-ssm"].security_group_ids == toset(["sg-0123456789abcdef0"])
    error_message = "The endpoint should be in the VPC and subnets it was given, behind the security group it was given."
  }

  assert {
    condition     = aws_vpc_endpoint.this["vpce-ldo-euw2-tst-ssm"].policy == data.aws_iam_policy_document.scope["account"].json
    error_message = "The endpoint should have the policy of the account scope."
  }

  assert {
    condition     = toset(keys(data.aws_iam_policy_document.scope)) == toset(["account"])
    error_message = "Only the scopes in use should have a policy document."
  }

  assert {
    condition     = aws_vpc_endpoint.this["vpce-ldo-euw2-tst-ssm"].tags == tomap({ Name = "vpce-ldo-euw2-tst-ssm" })
    error_message = "The key should be the Name tag."
  }

  assert {
    condition     = length(aws_vpc_endpoint.this["vpce-ldo-euw2-tst-ssm"].subnet_configuration) == 0
    error_message = "AWS should choose the addresses unless they are given."
  }
}

# The one statement of the default policy.
run "account_scope_takes_this_accounts_principals_only" {
  command = plan

  assert {
    condition     = length(data.aws_iam_policy_document.scope["account"].statement) == 1
    error_message = "The policy should have one statement."
  }

  assert {
    condition     = data.aws_iam_policy_document.scope["account"].statement[0].effect == "Allow" && data.aws_iam_policy_document.scope["account"].statement[0].actions == toset(["*"]) && data.aws_iam_policy_document.scope["account"].statement[0].resources == toset(["*"])
    error_message = "The statement should allow every action on every resource."
  }

  assert {
    condition     = one(data.aws_iam_policy_document.scope["account"].statement[0].principals).type == "*" && one(data.aws_iam_policy_document.scope["account"].statement[0].principals).identifiers == toset(["*"])
    error_message = "The principal should be *: a gateway endpoint takes no other."
  }

  assert {
    condition     = one(data.aws_iam_policy_document.scope["account"].statement[0].condition).test == "StringEquals" && one(data.aws_iam_policy_document.scope["account"].statement[0].condition).variable == "aws:PrincipalAccount" && one(data.aws_iam_policy_document.scope["account"].statement[0].condition).values == tolist(["111122223333"])
    error_message = "Only principals of this account should get through."
  }
}

run "organization_scope_takes_the_organisations_principals_only" {
  command = plan

  variables {
    organization_id = "o-exampleorgid"
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service            = "ssm"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        policy_scope       = "organization"
      }
    }
  }

  assert {
    condition     = one(data.aws_iam_policy_document.scope["organization"].statement[0].condition).test == "StringEquals" && one(data.aws_iam_policy_document.scope["organization"].statement[0].condition).variable == "aws:PrincipalOrgID" && one(data.aws_iam_policy_document.scope["organization"].statement[0].condition).values == tolist(["o-exampleorgid"])
    error_message = "Only principals of the organisation should get through."
  }

  assert {
    condition     = aws_vpc_endpoint.this["vpce-ldo-euw2-tst-ssm"].policy == data.aws_iam_policy_document.scope["organization"].json
    error_message = "The endpoint should have the policy of the organization scope."
  }
}

# Sent in full, because AWS keeps the policy an endpoint has when none is sent.
run "warns_when_an_endpoint_has_full_access" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service            = "ssm"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        policy_scope       = "full_access"
      }
    }
  }

  assert {
    condition     = length(data.aws_iam_policy_document.scope["full_access"].statement) == 1 && length(data.aws_iam_policy_document.scope["full_access"].statement[0].condition) == 0
    error_message = "Full access should be one statement with no condition."
  }

  assert {
    condition     = aws_vpc_endpoint.this["vpce-ldo-euw2-tst-ssm"].policy == data.aws_iam_policy_document.scope["full_access"].json
    error_message = "The full access policy should be sent, or an endpoint would keep the narrower one it had."
  }

  expect_failures = [check.endpoints_have_policies]
}

run "own_policy_wins_over_the_scope" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service            = "ssm"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        policy_scope       = "full_access"
        policy             = "{\"Statement\":[{\"Effect\":\"Allow\",\"Principal\":\"*\",\"Action\":\"ssm:GetParameter\",\"Resource\":\"*\"}]}"
      }
    }
  }

  assert {
    condition     = strcontains(aws_vpc_endpoint.this["vpce-ldo-euw2-tst-ssm"].policy, "ssm:GetParameter") && strcontains(output.policies["vpce-ldo-euw2-tst-ssm"], "ssm:GetParameter")
    error_message = "The endpoint should have the policy it was given."
  }
}

run "a_service_that_takes_no_policy_gets_none" {
  command = plan

  override_data {
    target = data.aws_vpc_endpoint_service.this
    values = {
      vpc_endpoint_policy_supported = false
    }
  }

  assert {
    condition     = output.policies["vpce-ldo-euw2-tst-ssm"] == null
    error_message = "A service that takes no policy should be sent none."
  }
}

run "warns_when_an_own_policy_is_not_sent" {
  command = plan

  override_data {
    target = data.aws_vpc_endpoint_service.this
    values = {
      vpc_endpoint_policy_supported = false
    }
  }

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service            = "ssm"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        policy             = "{\"Statement\":[]}"
      }
    }
  }

  assert {
    condition     = output.policies["vpce-ldo-euw2-tst-ssm"] == null
    error_message = "A service that takes no policy should be sent none."
  }

  expect_failures = [check.own_policies_are_sent]
}

run "policy_supported_answers_instead_of_the_lookup" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service            = "ssm"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        policy_supported   = true
      }
      "vpce-ldo-euw2-tst-other" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service            = "other"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        policy_supported   = false
      }
    }
  }

  assert {
    condition     = length(data.aws_vpc_endpoint_service.this) == 0
    error_message = "Nothing should be looked up when policy_supported is given."
  }

  assert {
    condition     = output.policies["vpce-ldo-euw2-tst-ssm"] == data.aws_iam_policy_document.scope["account"].json && output.policies["vpce-ldo-euw2-tst-other"] == null
    error_message = "policy_supported should decide whether a policy is sent."
  }
}

run "the_lookup_asks_for_the_service_and_its_type" {
  command = plan

  variables {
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
      }
    }
  }

  assert {
    condition     = data.aws_vpc_endpoint_service.this["vpce-ldo-euw2-tst-ssm"].service_name == "com.amazonaws.eu-west-2.ssm" && data.aws_vpc_endpoint_service.this["vpce-ldo-euw2-tst-ssm"].service_type == "Interface"
    error_message = "The lookup should ask for the interface service."
  }

  assert {
    condition     = data.aws_vpc_endpoint_service.this["vpce-ldo-euw2-tst-s3"].service_name == "com.amazonaws.eu-west-2.s3" && data.aws_vpc_endpoint_service.this["vpce-ldo-euw2-tst-s3"].service_type == "Gateway"
    error_message = "The lookup should ask for the gateway service, because S3 has both under one name."
  }
}

# The lookup goes to the provider's Region, whatever region says.
run "region_and_tags_pass_through" {
  command = plan

  variables {
    region = "eu-west-1"
    tags   = { Environment = "tst", Owner = "platform" }
    vpc_endpoints = {
      "vpce-ldo-euw1-tst-ssm" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service            = "ssm"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        tags               = { Owner = "network" }
      }
    }
  }

  assert {
    condition     = aws_vpc_endpoint.this["vpce-ldo-euw1-tst-ssm"].region == "eu-west-1" && aws_vpc_endpoint.this["vpce-ldo-euw1-tst-ssm"].service_name == "com.amazonaws.eu-west-1.ssm"
    error_message = "The endpoint and its service should be in the region that was given."
  }

  assert {
    condition     = data.aws_vpc_endpoint_service.this["vpce-ldo-euw1-tst-ssm"].service_name == "com.amazonaws.eu-west-2.ssm" && data.aws_vpc_endpoint_service.this["vpce-ldo-euw1-tst-ssm"].service_regions == null
    error_message = "The lookup should ask for the service under the name it has in the provider's Region."
  }

  assert {
    condition     = aws_vpc_endpoint.this["vpce-ldo-euw1-tst-ssm"].tags == tomap({ Environment = "tst", Name = "vpce-ldo-euw1-tst-ssm", Owner = "network" })
    error_message = "The module's tags, the Name tag and the endpoint's own tags should be merged, the endpoint's winning."
  }
}

run "a_service_in_another_region" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-kms" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service            = "kms"
        service_region     = "eu-west-1"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
      }
    }
  }

  assert {
    condition     = aws_vpc_endpoint.this["vpce-ldo-euw2-tst-kms"].service_name == "com.amazonaws.eu-west-1.kms" && aws_vpc_endpoint.this["vpce-ldo-euw2-tst-kms"].service_region == "eu-west-1"
    error_message = "The service should be the one of the other Region."
  }

  assert {
    condition     = data.aws_vpc_endpoint_service.this["vpce-ldo-euw2-tst-kms"].service_name == "com.amazonaws.eu-west-1.kms" && data.aws_vpc_endpoint_service.this["vpce-ldo-euw2-tst-kms"].service_regions == toset(["eu-west-1"])
    error_message = "The lookup should ask for the service of the other Region."
  }
}

run "an_aws_service_by_its_full_name" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-notebook" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service_name       = "aws.sagemaker.eu-west-2.notebook"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
      }
    }
  }

  assert {
    condition     = aws_vpc_endpoint.this["vpce-ldo-euw2-tst-notebook"].service_name == "aws.sagemaker.eu-west-2.notebook" && aws_vpc_endpoint.this["vpce-ldo-euw2-tst-notebook"].private_dns_enabled == true
    error_message = "An AWS service given by its full name should keep that name and have private DNS."
  }
}

run "another_providers_endpoint_service" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-partner" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service_name       = "com.amazonaws.vpce.eu-west-2.vpce-svc-0123456789abcdef0"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        auto_accept        = true
      }
    }
  }

  assert {
    condition     = aws_vpc_endpoint.this["vpce-ldo-euw2-tst-partner"].service_name == "com.amazonaws.vpce.eu-west-2.vpce-svc-0123456789abcdef0" && aws_vpc_endpoint.this["vpce-ldo-euw2-tst-partner"].auto_accept == true
    error_message = "The full name and auto_accept should pass through."
  }

  assert {
    condition     = aws_vpc_endpoint.this["vpce-ldo-euw2-tst-partner"].private_dns_enabled == false
    error_message = "Private DNS should be off for another provider's service, which may have no private DNS name."
  }
}

run "warns_when_private_dns_is_off" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-dynamodb" = {
        vpc_id              = "vpc-0123456789abcdef0"
        service             = "dynamodb"
        subnet_ids          = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids  = ["sg-0123456789abcdef0"]
        private_dns_enabled = false
      }
    }
  }

  assert {
    condition     = aws_vpc_endpoint.this["vpce-ldo-euw2-tst-dynamodb"].private_dns_enabled == false
    error_message = "Private DNS should be off when it is turned off."
  }

  expect_failures = [check.private_dns_is_on]
}

run "warns_when_an_interface_endpoint_has_one_subnet" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service            = "ssm"
        subnet_ids         = ["subnet-0123456789abcdef0"]
        security_group_ids = ["sg-0123456789abcdef0"]
      }
    }
  }

  expect_failures = [check.interface_endpoints_span_two_zones]
}

run "own_addresses_in_each_subnet" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id  = "vpc-0123456789abcdef0"
        service = "ssm"
        subnet_configuration = [
          { subnet_id = "subnet-0123456789abcdef0", ipv4 = "10.0.0.10", ipv6 = "2001:db8::10" },
          { subnet_id = "subnet-0123456789abcdef1", ipv4 = "10.0.1.10" },
        ]
        security_group_ids = ["sg-0123456789abcdef0"]
      }
    }
  }

  assert {
    condition     = aws_vpc_endpoint.this["vpce-ldo-euw2-tst-ssm"].subnet_ids == toset(["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"])
    error_message = "The subnets should be those of subnet_configuration."
  }

  assert {
    condition     = { for subnet in aws_vpc_endpoint.this["vpce-ldo-euw2-tst-ssm"].subnet_configuration : subnet.subnet_id => subnet.ipv4 } == { "subnet-0123456789abcdef0" = "10.0.0.10", "subnet-0123456789abcdef1" = "10.0.1.10" }
    error_message = "Each subnet should have the IPv4 address it was given."
  }

  assert {
    condition     = one([for subnet in aws_vpc_endpoint.this["vpce-ldo-euw2-tst-ssm"].subnet_configuration : subnet.ipv6 if subnet.subnet_id == "subnet-0123456789abcdef0"]) == "2001:db8::10"
    error_message = "The first subnet should have the IPv6 address it was given."
  }
}

run "address_type_dns_options_and_timeouts_pass_through" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-s3" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service            = "s3"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        ip_address_type    = "dualstack"
        dns_options        = { dns_record_ip_type = "dualstack", private_dns_only_for_inbound_resolver_endpoint = true }
        timeouts           = { create = "20m", update = "21m", delete = "22m" }
      }
    }
  }

  assert {
    condition     = aws_vpc_endpoint.this["vpce-ldo-euw2-tst-s3"].ip_address_type == "dualstack" && aws_vpc_endpoint.this["vpce-ldo-euw2-tst-s3"].dns_options[0].dns_record_ip_type == "dualstack" && aws_vpc_endpoint.this["vpce-ldo-euw2-tst-s3"].dns_options[0].private_dns_only_for_inbound_resolver_endpoint == true
    error_message = "The address type and the DNS options should pass through."
  }

  assert {
    condition     = aws_vpc_endpoint.this["vpce-ldo-euw2-tst-s3"].timeouts.create == "20m" && aws_vpc_endpoint.this["vpce-ldo-euw2-tst-s3"].timeouts.update == "21m" && aws_vpc_endpoint.this["vpce-ldo-euw2-tst-s3"].timeouts.delete == "22m"
    error_message = "The timeouts should pass through."
  }
}

run "gateway_endpoint" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-s3" = {
        vpc_id            = "vpc-0123456789abcdef0"
        service           = "s3"
        vpc_endpoint_type = "Gateway"
        route_table_ids   = ["rtb-0123456789abcdef0"]
      }
      "vpce-ldo-euw2-tst-dynamodb" = {
        vpc_id            = "vpc-0123456789abcdef0"
        service           = "dynamodb"
        vpc_endpoint_type = "Gateway"
        route_table_ids   = []
      }
    }
  }

  assert {
    condition     = aws_vpc_endpoint.this["vpce-ldo-euw2-tst-s3"].vpc_endpoint_type == "Gateway" && aws_vpc_endpoint.this["vpce-ldo-euw2-tst-s3"].route_table_ids == toset(["rtb-0123456789abcdef0"]) && aws_vpc_endpoint.this["vpce-ldo-euw2-tst-s3"].private_dns_enabled == false
    error_message = "A gateway endpoint should have its route tables and no private DNS."
  }

  assert {
    condition     = length(aws_vpc_endpoint.this["vpce-ldo-euw2-tst-dynamodb"].route_table_ids) == 0
    error_message = "An empty list should take every route table off."
  }

  assert {
    condition     = aws_vpc_endpoint.this["vpce-ldo-euw2-tst-s3"].policy == data.aws_iam_policy_document.scope["account"].json
    error_message = "A gateway endpoint should have the policy of the account scope too."
  }

  assert {
    condition     = toset(keys(output.prefix_list_ids)) == toset(["vpce-ldo-euw2-tst-s3", "vpce-ldo-euw2-tst-dynamodb"]) && length(output.dns_names) == 0
    error_message = "A gateway endpoint should have a prefix list and no DNS name."
  }
}

# None of these has a policy, so none is looked up and none is sent.
run "endpoints_of_every_other_type" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-firewall" = {
        vpc_id            = "vpc-0123456789abcdef0"
        vpc_endpoint_type = "GatewayLoadBalancer"
        service_name      = "com.amazonaws.vpce.eu-west-2.vpce-svc-0123456789abcdef0"
        subnet_ids        = ["subnet-0123456789abcdef0"]
      }
      "vpce-ldo-euw2-tst-database" = {
        vpc_id                     = "vpc-0123456789abcdef0"
        vpc_endpoint_type          = "Resource"
        resource_configuration_arn = "arn:aws:vpc-lattice:eu-west-2:111122223333:resourceconfiguration/rcfg-0123456789abcdef0"
        subnet_ids                 = ["subnet-0123456789abcdef0"]
        security_group_ids         = ["sg-0123456789abcdef0"]
        private_dns_enabled        = true
        dns_options                = { private_dns_preference = "SPECIFIED_DOMAINS_ONLY", private_dns_specified_domains = ["example.com"] }
      }
      "vpce-ldo-euw2-tst-network" = {
        vpc_id              = "vpc-0123456789abcdef0"
        vpc_endpoint_type   = "ServiceNetwork"
        service_network_arn = "arn:aws:vpc-lattice:eu-west-2:111122223333:servicenetwork/sn-0123456789abcdef0"
        subnet_ids          = ["subnet-0123456789abcdef0"]
      }
      "vpce-ldo-euw2-tst-segment" = {
        vpc_id                     = "vpc-0123456789abcdef0"
        vpc_endpoint_type          = "Tunnel"
        resource_configuration_arn = "arn:aws:vpc-lattice:eu-west-2:111122223333:resourceconfiguration/rcfg-0123456789abcdef1"
        subnet_ids                 = ["subnet-0123456789abcdef0"]
      }
    }
  }

  assert {
    condition     = length(data.aws_vpc_endpoint_service.this) == 0 && alltrue([for policy in values(output.policies) : policy == null])
    error_message = "A type that takes no policy should be neither looked up nor sent one."
  }

  assert {
    condition     = aws_vpc_endpoint.this["vpce-ldo-euw2-tst-database"].resource_configuration_arn == "arn:aws:vpc-lattice:eu-west-2:111122223333:resourceconfiguration/rcfg-0123456789abcdef0" && aws_vpc_endpoint.this["vpce-ldo-euw2-tst-network"].service_network_arn == "arn:aws:vpc-lattice:eu-west-2:111122223333:servicenetwork/sn-0123456789abcdef0"
    error_message = "The ARNs should pass through."
  }

  assert {
    condition     = aws_vpc_endpoint.this["vpce-ldo-euw2-tst-database"].dns_options[0].private_dns_preference == "SPECIFIED_DOMAINS_ONLY" && aws_vpc_endpoint.this["vpce-ldo-euw2-tst-database"].dns_options[0].private_dns_specified_domains == toset(["example.com"])
    error_message = "The private DNS preference and its domains should pass through."
  }
}

# Applied with the mocked provider: none of the references is known when the plan is made.
run "references_known_only_after_apply" {
  command = apply

  module {
    source = "./tests/by_reference"
  }

  assert {
    condition     = output.vpc_endpoints["vpce-ldo-euw2-tst-ssm"].vpc_id == output.vpc_id && output.vpc_endpoints["vpce-ldo-euw2-tst-ssm"].subnet_ids == toset(["subnet-0123456789abcdef0"]) && output.vpc_endpoints["vpce-ldo-euw2-tst-ssm"].security_group_ids == toset(["sg-0123456789abcdef0"])
    error_message = "An endpoint should take a VPC, subnets and a security group made in the same run."
  }

  assert {
    condition     = strcontains(output.policies["vpce-ldo-euw2-tst-ssm"], "aws:SourceVpc")
    error_message = "An endpoint should take a policy that names something made in the same run."
  }

  assert {
    condition     = output.vpc_endpoints["vpce-ldo-euw2-tst-service"].service_name == "com.amazonaws.vpce.eu-west-2.vpce-svc-0123456789abcdef0" && output.vpc_endpoints["vpce-ldo-euw2-tst-service"].private_dns_enabled == false
    error_message = "An endpoint should take an endpoint service made in the same run."
  }

  assert {
    condition     = output.vpc_endpoints["vpce-ldo-euw2-tst-s3"].route_table_ids == toset(["rtb-0123456789abcdef0"])
    error_message = "A gateway endpoint should take a route table made in the same run."
  }

  assert {
    condition     = output.vpc_endpoints["workloads/ecr.api"].security_group_ids == toset(["sg-0123456789abcdef0"]) && output.vpc_endpoints["workloads/ecr.api"].subnet_ids == toset(["subnet-0123456789abcdef0"]) && output.vpc_endpoints["workloads/s3"].route_table_ids == toset(["rtb-0123456789abcdef0"])
    error_message = "A preset should take subnets, a security group and a route table made in the same run."
  }

  assert {
    condition     = output.preset_endpoint_counts == { workloads = { interface = 3, gateway = 1, billed = 6 } }
    error_message = "The endpoints of a preset should be counted whatever is known."
  }
}

run "warns_when_there_are_no_endpoints" {
  command = plan

  variables {
    vpc_endpoints = {}
  }

  expect_failures = [check.has_vpc_endpoints]
}

run "refuses_an_endpoint_without_a_service" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id             = "vpc-0123456789abcdef0"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
      }
    }
  }

  expect_failures = [var.vpc_endpoints]
}

run "refuses_a_service_given_twice" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service            = "ssm"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        service_name       = "com.amazonaws.eu-west-2.ssm"
      }
    }
  }

  expect_failures = [var.vpc_endpoints]
}

run "refuses_a_full_name_in_service" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service            = "com.amazonaws.eu-west-2.ssm"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
      }
    }
  }

  expect_failures = [var.vpc_endpoints]
}

run "refuses_a_malformed_vpc_id" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id             = "ssm-vpc"
        service            = "ssm"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
      }
    }
  }

  expect_failures = [var.vpc_endpoints]
}

run "refuses_an_unknown_type" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service            = "ssm"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        vpc_endpoint_type  = "interface"
      }
    }
  }

  expect_failures = [var.vpc_endpoints]
}

run "refuses_a_resource_endpoint_with_a_service" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service            = "ssm"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        vpc_endpoint_type  = "Resource"
      }
    }
  }

  expect_failures = [var.vpc_endpoints]
}

run "refuses_a_service_network_endpoint_with_a_resource_configuration" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id                     = "vpc-0123456789abcdef0"
        subnet_ids                 = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids         = ["sg-0123456789abcdef0"]
        vpc_endpoint_type          = "ServiceNetwork"
        resource_configuration_arn = "arn:aws:vpc-lattice:eu-west-2:111122223333:resourceconfiguration/rcfg-0123456789abcdef0"
      }
    }
  }

  expect_failures = [var.vpc_endpoints]
}

run "refuses_an_interface_endpoint_with_a_service_network" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id              = "vpc-0123456789abcdef0"
        subnet_ids          = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids  = ["sg-0123456789abcdef0"]
        service_network_arn = "arn:aws:vpc-lattice:eu-west-2:111122223333:servicenetwork/sn-0123456789abcdef0"
      }
    }
  }

  expect_failures = [var.vpc_endpoints]
}

run "refuses_an_interface_endpoint_without_a_subnet" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service            = "ssm"
        security_group_ids = ["sg-0123456789abcdef0"]
      }
    }
  }

  expect_failures = [var.vpc_endpoints]
}

# AWS would attach the VPC's default security group.
run "refuses_an_interface_endpoint_without_a_security_group" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id     = "vpc-0123456789abcdef0"
        service    = "ssm"
        subnet_ids = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
      }
    }
  }

  expect_failures = [var.vpc_endpoints]
}

run "refuses_a_gateway_endpoint_with_a_subnet" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id            = "vpc-0123456789abcdef0"
        service           = "s3"
        subnet_ids        = ["subnet-0123456789abcdef0"]
        vpc_endpoint_type = "Gateway"
      }
    }
  }

  expect_failures = [var.vpc_endpoints]
}

run "refuses_a_gateway_endpoint_with_a_security_group" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service            = "s3"
        security_group_ids = ["sg-0123456789abcdef0"]
        vpc_endpoint_type  = "Gateway"
      }
    }
  }

  expect_failures = [var.vpc_endpoints]
}

run "refuses_a_gateway_endpoint_with_private_dns" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id              = "vpc-0123456789abcdef0"
        service             = "s3"
        vpc_endpoint_type   = "Gateway"
        private_dns_enabled = true
      }
    }
  }

  expect_failures = [var.vpc_endpoints]
}

run "refuses_route_tables_on_an_interface_endpoint" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service            = "ssm"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        route_table_ids    = ["rtb-0123456789abcdef0"]
      }
    }
  }

  expect_failures = [var.vpc_endpoints]
}

run "refuses_subnets_given_twice" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id               = "vpc-0123456789abcdef0"
        service              = "ssm"
        subnet_ids           = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids   = ["sg-0123456789abcdef0"]
        subnet_configuration = [{ subnet_id = "subnet-0123456789abcdef0", ipv4 = "10.0.0.10" }]
      }
    }
  }

  expect_failures = [var.vpc_endpoints]
}

run "refuses_a_subnet_configuration_without_an_address" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id               = "vpc-0123456789abcdef0"
        service              = "ssm"
        security_group_ids   = ["sg-0123456789abcdef0"]
        subnet_configuration = [{ subnet_id = "subnet-0123456789abcdef0" }, { subnet_id = "subnet-0123456789abcdef1", ipv4 = "10.0.1.10" }]
      }
    }
  }

  expect_failures = [var.vpc_endpoints]
}

run "refuses_a_malformed_subnet_id" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service            = "ssm"
        subnet_ids         = ["subnet-0123456789abcdef0", "private-a"]
        security_group_ids = ["sg-0123456789abcdef0"]
      }
    }
  }

  expect_failures = [var.vpc_endpoints]
}

run "refuses_a_malformed_subnet_id_in_subnet_configuration" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id               = "vpc-0123456789abcdef0"
        service              = "ssm"
        security_group_ids   = ["sg-0123456789abcdef0"]
        subnet_configuration = [{ subnet_id = "private-a", ipv4 = "10.0.0.10" }, { subnet_id = "subnet-0123456789abcdef1", ipv4 = "10.0.1.10" }]
      }
    }
  }

  expect_failures = [var.vpc_endpoints]
}

run "refuses_a_malformed_security_group_id" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service            = "ssm"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["secgrp-ldo-euw2-tst-001"]
      }
    }
  }

  expect_failures = [var.vpc_endpoints]
}

run "refuses_a_malformed_route_table_id" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id            = "vpc-0123456789abcdef0"
        service           = "s3"
        vpc_endpoint_type = "Gateway"
        route_table_ids   = ["private"]
      }
    }
  }

  expect_failures = [var.vpc_endpoints]
}

run "refuses_an_unknown_policy_scope" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service            = "ssm"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        policy_scope       = "everyone"
      }
    }
  }

  expect_failures = [var.vpc_endpoints]
}

run "refuses_the_organization_scope_without_an_organization_id" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service            = "ssm"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        policy_scope       = "organization"
      }
    }
  }

  expect_failures = [var.vpc_endpoints]
}

run "refuses_a_malformed_organization_id" {
  command = plan

  variables {
    organization_id = "111122223333"
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service            = "ssm"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
      }
    }
  }

  expect_failures = [var.organization_id]
}

run "refuses_a_policy_that_is_not_json" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service            = "ssm"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        policy             = "everything"
      }
    }
  }

  expect_failures = [var.vpc_endpoints]
}

# The provider sends nothing for an empty string, so it would look like a policy and be none.
run "refuses_an_empty_policy" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id             = "vpc-0123456789abcdef0"
        service            = "ssm"
        subnet_ids         = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
        security_group_ids = ["sg-0123456789abcdef0"]
        policy             = ""
      }
    }
  }

  expect_failures = [var.vpc_endpoints]
}

run "refuses_a_policy_on_a_type_that_takes_none" {
  command = plan

  variables {
    vpc_endpoints = {
      "vpce-ldo-euw2-tst-ssm" = {
        vpc_id            = "vpc-0123456789abcdef0"
        subnet_ids        = ["subnet-0123456789abcdef0"]
        vpc_endpoint_type = "GatewayLoadBalancer"
        service_name      = "com.amazonaws.vpce.eu-west-2.vpce-svc-0123456789abcdef0"
        policy            = "{\"Statement\":[]}"
      }
    }
  }

  expect_failures = [var.vpc_endpoints]
}
