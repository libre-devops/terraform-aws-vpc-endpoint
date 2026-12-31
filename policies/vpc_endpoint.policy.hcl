# The secure defaults of this module's endpoints. In an HCP Terraform or Terraform Enterprise policy set they check
# every aws_vpc_endpoint in a plan, whichever module or resource block it comes from.
policy {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0.0, < 7.0.0"
    }
  }
}

resource_policy "aws_vpc_endpoint" "interface_endpoint_has_security_groups" {
  enforcement_level = "advisory"

  filter = attrs.vpc_endpoint_type == "Interface"

  enforce {
    # The groups of a new endpoint that names none are not known until AWS has attached the VPC's default group, and then
    # there is one. So this finds an endpoint whose groups are taken off, and cannot tell a default group from another.
    condition     = attrs.security_group_ids != null ? core::length(attrs.security_group_ids) > 0 : false
    error_message = "Set security_group_ids to a group that lets in TCP 443 from whatever calls the service."
  }
}

resource_policy "aws_vpc_endpoint" "interface_endpoint_has_private_dns" {
  enforcement_level = "advisory"

  # Another provider's endpoint service has an id, vpce-svc-..., in its name, and may have no private DNS name.
  filter = attrs.vpc_endpoint_type == "Interface" && (attrs.service_name != null ? core::contains_substring(attrs.service_name, ".vpce-svc-") == false : false)

  enforce {
    condition     = attrs.private_dns_enabled == true
    error_message = "Set private_dns_enabled to true, so that the service's normal name answers with the endpoint's private addresses. This does not apply to a service without private DNS, such as DynamoDB."
  }
}

resource_policy "aws_vpc_endpoint" "vpc_endpoint_has_a_name" {
  enforcement_level = "advisory"

  enforce {
    condition     = core::try(attrs.tags["Name"] != null && attrs.tags["Name"] != "", false)
    error_message = "Set a Name tag, because an endpoint has no other name than its id."
  }
}
