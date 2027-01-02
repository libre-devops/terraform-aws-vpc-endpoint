# check blocks run after every plan and apply and emit a warning (without blocking) when an
# invariant is violated. They are the place to enforce module-wide consistency.

# The module does nothing without at least one endpoint.
check "has_vpc_endpoints" {
  assert {
    condition     = length(var.vpc_endpoints) + length(var.presets) > 0
    error_message = "No vpc_endpoints and no presets were supplied, so this module creates nothing."
  }
}

# Without a policy the endpoint is a way out for data with somebody else's keys.
check "endpoints_have_policies" {
  assert {
    condition     = alltrue([for endpoint in values(local.vpc_endpoints) : endpoint.policy_scope != "full_access" || endpoint.policy != null])
    error_message = "An endpoint has policy_scope = \"full_access\" and no policy of its own, so credentials of any AWS account get through it. Use account or organization, or give it a policy."
  }
}

# The service takes no policy, so what was written is nowhere in force.
check "own_policies_are_sent" {
  assert {
    condition     = alltrue([for name, endpoint in local.vpc_endpoints : local.policy_supported[name] ? true : endpoint.policy == null])
    error_message = "An endpoint has a policy of its own, but its service takes none, so the policy was not sent and everything gets through. Restrict it with security_group_ids and IAM policies instead."
  }
}

check "interface_endpoints_span_two_zones" {
  assert {
    condition     = alltrue([for endpoint in values(local.vpc_endpoints) : endpoint.vpc_endpoint_type != "Interface" || length(endpoint.subnet_ids) != 1])
    error_message = "An interface endpoint has one subnet only, so it goes when its Availability Zone does. Add a subnet in a second zone: each one is billed by the hour."
  }
}

# The service's normal name then answers with its public addresses, which a private subnet cannot reach.
check "private_dns_is_on" {
  assert {
    condition     = alltrue([for endpoint in values(local.vpc_endpoints) : endpoint.vpc_endpoint_type != "Interface" || !endpoint.is_aws_service || endpoint.private_dns_enabled != false])
    error_message = "An interface endpoint to an AWS service has private_dns_enabled = false, so only callers that use the endpoint's own DNS name go through it. Fine for a service without private DNS, such as DynamoDB, or when your code uses that name."
  }
}
