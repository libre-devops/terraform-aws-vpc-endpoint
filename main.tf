# VPC endpoints keyed by name. An endpoint made from its VPC, service, subnets and security groups is an
# interface endpoint that answers on the service's normal name and takes this account's credentials only.
# Each default can be changed for an endpoint.

# The provider's own Region, because the service lookup below can ask no other.
data "aws_region" "current" {}

data "aws_caller_identity" "current" {}

locals {
  # A region that was given is known at plan, even when the data source has to wait for apply.
  region = var.region != null ? var.region : data.aws_region.current.region

  # Another provider's endpoint service has an id, vpce-svc-..., in its name. AWS's own services do not.
  vpc_endpoints = {
    for name, endpoint in var.vpc_endpoints : name => merge(endpoint, {
      is_aws_service = endpoint.service != null ? true : endpoint.service_name == null ? false : !strcontains(endpoint.service_name, ".vpce-svc-")
      service_name   = endpoint.service != null ? "com.amazonaws.${endpoint.service_region != null ? endpoint.service_region : local.region}.${endpoint.service}" : endpoint.service_name
      subnet_ids     = length(endpoint.subnet_configuration) > 0 ? [for subnet in endpoint.subnet_configuration : subnet.subnet_id] : endpoint.subnet_ids
      takes_policy   = contains(["Gateway", "Interface"], endpoint.vpc_endpoint_type)
    })
  }

  scope_conditions = {
    account      = { "aws:PrincipalAccount" = data.aws_caller_identity.current.account_id }
    organization = { "aws:PrincipalOrgID" = var.organization_id }
    full_access  = {}
  }

  # Whether an endpoint takes a policy: its type has to, and so does its service.
  policy_supported = {
    for name, endpoint in local.vpc_endpoints : name => !endpoint.takes_policy ? false : (
      endpoint.policy_supported != null ? endpoint.policy_supported : coalesce(data.aws_vpc_endpoint_service.this[name].vpc_endpoint_policy_supported, false)
    )
  }

  policies = {
    for name, endpoint in local.vpc_endpoints : name => !local.policy_supported[name] ? null : (
      endpoint.policy != null ? endpoint.policy : data.aws_iam_policy_document.scope[endpoint.policy_scope].json
    )
  }
}

# AWS refuses a policy on a service that takes none, so ask first. The answer comes from the provider's
# Region, where the same service goes by that Region's name.
data "aws_vpc_endpoint_service" "this" {
  for_each = { for name, endpoint in local.vpc_endpoints : name => endpoint if endpoint.takes_policy && endpoint.policy_supported == null }

  service_name = (
    each.value.service_region != null ? each.value.service_name :
    replace(each.value.service_name, ".${local.region}.", ".${data.aws_region.current.region}.")
  )
  service_regions = each.value.service_region != null ? [each.value.service_region] : null

  # Amazon S3 and DynamoDB have a gateway and an interface service under one name.
  service_type = each.value.vpc_endpoint_type
}

# Full access is written out too. AWS keeps the policy an endpoint has when none is sent, so leaving it
# out would change nothing on an endpoint that already has a narrower one.
data "aws_iam_policy_document" "scope" {
  for_each = toset([for endpoint in values(var.vpc_endpoints) : endpoint.policy_scope])

  statement {
    sid       = { account = "OnlyThisAccount", organization = "OnlyThisOrganization", full_access = "FullAccess" }[each.key]
    effect    = "Allow"
    actions   = ["*"]
    resources = ["*"]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    dynamic "condition" {
      for_each = local.scope_conditions[each.key]

      content {
        test     = "StringEquals"
        variable = condition.key
        values   = [condition.value]
      }
    }
  }
}

resource "aws_vpc_endpoint" "this" {
  for_each = local.vpc_endpoints

  region = var.region
  tags   = merge(var.tags, { Name = each.key }, each.value.tags)

  vpc_id            = each.value.vpc_id
  vpc_endpoint_type = each.value.vpc_endpoint_type

  service_name               = each.value.service_name
  service_region             = each.value.service_region
  resource_configuration_arn = each.value.resource_configuration_arn
  service_network_arn        = each.value.service_network_arn
  auto_accept                = each.value.auto_accept

  # An empty list would take off what AWS attached by itself, at every plan.
  subnet_ids         = length(each.value.subnet_ids) > 0 ? each.value.subnet_ids : null
  security_group_ids = length(each.value.security_group_ids) > 0 ? each.value.security_group_ids : null
  route_table_ids    = each.value.route_table_ids

  policy              = local.policies[each.key]
  ip_address_type     = each.value.ip_address_type
  private_dns_enabled = each.value.private_dns_enabled != null ? each.value.private_dns_enabled : each.value.vpc_endpoint_type == "Interface" && each.value.is_aws_service

  dynamic "dns_options" {
    for_each = each.value.dns_options != null ? [each.value.dns_options] : []

    content {
      dns_record_ip_type                             = dns_options.value.dns_record_ip_type
      private_dns_only_for_inbound_resolver_endpoint = dns_options.value.private_dns_only_for_inbound_resolver_endpoint
      private_dns_preference                         = dns_options.value.private_dns_preference
      private_dns_specified_domains                  = dns_options.value.private_dns_specified_domains
    }
  }

  dynamic "subnet_configuration" {
    for_each = each.value.subnet_configuration

    content {
      subnet_id = subnet_configuration.value.subnet_id
      ipv4      = subnet_configuration.value.ipv4
      ipv6      = subnet_configuration.value.ipv6
    }
  }

  timeouts {
    create = each.value.timeouts.create
    update = each.value.timeouts.update
    delete = each.value.timeouts.delete
  }
}
