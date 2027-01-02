# VPC endpoints keyed by name, and presets, each of which is every endpoint a workload needs as one entry.
# An endpoint made from its VPC, service, subnets and security groups is an interface endpoint that answers
# on the service's normal name and takes this account's credentials only. Each default can be changed for an
# endpoint.

# The provider's own Region, because the service lookup below can ask no other.
data "aws_region" "current" {}

data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

# --- The presets ------------------------------------------------------------------------------------

locals {
  # What each preset needs with no way to the internet, by the short names of the services. Every name is in
  # https://docs.aws.amazon.com/vpc/latest/privatelink/aws-services-privatelink-support.html
  preset_services = {
    # An instance with SSM Agent 3.3.40.0 or later. An older one needs ec2messages too, which Regions
    # launched in 2024 and later do not have.
    # https://docs.aws.amazon.com/systems-manager/latest/userguide/setup-create-vpc.html
    # https://docs.aws.amazon.com/systems-manager/latest/userguide/systems-manager-setting-up-messageAPIs.html
    session-manager = { interface = ["ssm", "ssmmessages"], gateway = [] }

    # A task on platform version 1.4.0 or later that pulls its image from Amazon ECR, whose layers are in
    # Amazon S3, and writes its log with the awslogs driver. Fargate needs none of the endpoints for ECS.
    # https://docs.aws.amazon.com/AmazonECR/latest/userguide/vpc-endpoints.html
    # https://docs.aws.amazon.com/AmazonECS/latest/developerguide/vpc-endpoints.html
    ecs-fargate = { interface = ["ecr.api", "ecr.dkr", "logs"], gateway = ["s3"] }

    # https://docs.aws.amazon.com/AmazonECS/latest/developerguide/ecs-exec.html
    ecs-exec = { interface = ["ssmmessages"], gateway = [] }

    # https://docs.aws.amazon.com/secretsmanager/latest/userguide/vpc-endpoint-overview.html
    secrets-manager = { interface = ["secretsmanager"], gateway = [] }

    # https://docs.aws.amazon.com/systems-manager/latest/userguide/setup-create-vpc.html
    ssm-parameters = { interface = ["ssm"], gateway = [] }

    # https://docs.aws.amazon.com/kms/latest/developerguide/vpce-create-endpoint.html
    kms = { interface = ["kms"], gateway = [] }

    # https://docs.aws.amazon.com/IAM/latest/UserGuide/reference_sts_vpc_endpoint_create.html
    sts = { interface = ["sts"], gateway = [] }

    # https://docs.aws.amazon.com/lambda/latest/dg/configuration-vpc-endpoints.html
    lambda-invoke = { interface = ["lambda"], gateway = [] }

    # https://docs.aws.amazon.com/AmazonCloudWatch/latest/logs/cloudwatch-logs-and-interface-VPC.html
    cloudwatch-logs = { interface = ["logs"], gateway = [] }
  }

  # One endpoint for each service, however many names of the entry need it.
  services_by_preset = {
    for label, preset in var.presets : label => {
      Interface = distinct(flatten([for name in preset.services : local.preset_services[name].interface]))
      Gateway   = preset.create_gateway_endpoints ? distinct(flatten([for name in preset.services : local.preset_services[name].gateway])) : []
    }
  }

  # The endpoints of the presets, each written out as an entry of vpc_endpoints would be.
  preset_endpoints = merge(flatten([
    for label, preset in var.presets : [
      for type, services in local.services_by_preset[label] : {
        for service in services : "${label}/${service}" => {
          vpc_id                     = preset.vpc_id
          vpc_endpoint_type          = type
          service                    = service
          service_name               = null
          service_region             = null
          resource_configuration_arn = null
          service_network_arn        = null
          auto_accept                = null
          subnet_ids                 = type == "Interface" ? preset.subnet_ids : []
          subnet_configuration       = []
          security_group_ids         = type == "Interface" ? preset.security_group_ids : []
          route_table_ids            = type == "Gateway" ? preset.route_table_ids : null
          private_dns_enabled        = type == "Interface" && preset.private_dns_enabled
          ip_address_type            = type == "Interface" ? preset.ip_address_type : null
          dns_options                = null
          policy_scope               = preset.policy_scope
          policy                     = lookup(preset.policies, service, null)
          policy_supported           = null
          tags                       = preset.tags
          timeouts                   = preset.timeouts
        }
      }
    ]
  ])...)

  # The gateway endpoints for s3 that image layers go through, each with the scope of its policy.
  image_layer_scopes = {
    for name, endpoint in local.preset_endpoints : name => endpoint.policy_scope
    if endpoint.vpc_endpoint_type == "Gateway" && endpoint.service == "s3" && endpoint.policy == null && endpoint.policy_scope != "full_access"
  }
}

# --- The endpoints and their policies ---------------------------------------------------------------

locals {
  # A region that was given is known at plan, even when the data source has to wait for apply.
  region = var.region != null ? var.region : data.aws_region.current.region

  # Another provider's endpoint service has an id, vpce-svc-..., in its name. AWS's own services do not.
  vpc_endpoints = {
    for name, endpoint in merge(var.vpc_endpoints, local.preset_endpoints) : name => merge(endpoint, {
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
      endpoint.policy != null ? endpoint.policy :
      contains(keys(local.image_layer_scopes), name) ? data.aws_iam_policy_document.image_layers[endpoint.policy_scope].json :
      data.aws_iam_policy_document.scope[endpoint.policy_scope].json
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
  for_each = toset(concat([for endpoint in values(var.vpc_endpoints) : endpoint.policy_scope], [for preset in values(var.presets) : preset.policy_scope]))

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

# An image layer is fetched from a bucket of AWS's own, through an address that Amazon ECR signed, so
# neither scope lets it through.
# https://docs.aws.amazon.com/AmazonECR/latest/userguide/vpc-endpoints.html#ecr-minimum-s3-perms
# https://github.com/aws-samples/data-perimeter-policy-examples/blob/main/service_owned_resources.md
data "aws_iam_policy_document" "image_layers" {
  for_each = toset(values(local.image_layer_scopes))

  source_policy_documents = [data.aws_iam_policy_document.scope[each.key].json]

  statement {
    sid       = "ImageLayers"
    effect    = "Allow"
    actions   = ["s3:GetObject"]
    resources = ["arn:${data.aws_partition.current.partition}:s3:::prod-${local.region}-starport-layer-bucket/*"]

    principals {
      type        = "*"
      identifiers = ["*"]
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
