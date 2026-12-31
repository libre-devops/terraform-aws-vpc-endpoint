variable "organization_id" {
  description = "Id of the AWS organisation, such as o-exampleorgid. Needed by the endpoints with policy_scope = \"organization\", and used for nothing else."
  type        = string
  default     = null

  validation {
    condition     = var.organization_id == null ? true : can(regex("^o-[a-z0-9]{10,32}$", var.organization_id))
    error_message = "organization_id must be o- and 10 to 32 lowercase letters or digits, such as o-exampleorgid."
  }
}

variable "region" {
  description = "Region to create the endpoints in, which has to be the Region of their VPC. Unset means the provider's region. Set it when the module call has depends_on: the region is then known at plan, and the endpoints keep their service name."
  type        = string
  default     = null
}

variable "tags" {
  description = "Tags to apply to the endpoints. Each one also gets a Name tag, which is its own name."
  type        = map(string)
  default     = {}
  nullable    = false
}

variable "vpc_endpoints" {
  description = <<-EOT
    VPC endpoints to create, keyed by name, which becomes the Name tag. Each one takes vpc_id, by
    reference, and exactly one of these:
    - service, the short name of an AWS service, such as ssm, logs, kms or ecr.dkr. The module writes
      com.amazonaws.<region>.<service>.
    - service_name, the full name, for another provider's endpoint service or an AWS service whose name
      has another shape.
    - resource_configuration_arn, for the types Resource and Tunnel.
    - service_network_arn, for the type ServiceNetwork.

    Secure defaults, each of which can be changed for an endpoint:
    - vpc_endpoint_type = "Interface". The others are Gateway, GatewayLoadBalancer, Resource,
      ServiceNetwork and Tunnel.
    - private_dns_enabled is true for an interface endpoint to an AWS service, so the service's normal
      name answers with the endpoint's private addresses, and false for every other endpoint. The VPC
      needs DNS support and DNS hostnames on.
    - policy_scope = "account", so only credentials of this account get through. "organization" lets in
      those of the organisation in organization_id, and "full_access" everybody's.

    NETWORK: an interface endpoint needs at least one subnet, each in an Availability Zone of its own,
    and at least one security group that lets in TCP 443 from whatever calls the service. subnet_ids is
    the list of subnets. subnet_configuration is the same list with an address of your own in each
    subnet, so give one or the other. A gateway endpoint takes route_table_ids and none of these: unset
    leaves the route tables of the endpoint alone, and [] takes them all off.

    POLICY: policy is a JSON document of your own, and wins over policy_scope. Only a Gateway or an
    Interface endpoint has a policy, and only where the service takes one. The module asks AWS, in the
    provider's Region. policy_supported answers instead, for a service that cannot be looked up there.

    service_region is the Region of the service, when it is not that of the VPC. auto_accept accepts the
    connection to an endpoint service of this same account. ip_address_type and dns_options are left to
    AWS unless given. tags are added to the module's tags. timeouts sets the timeouts of an endpoint;
    each key left unset uses the provider's default.
  EOT
  type = map(object({
    vpc_id = string

    service                    = optional(string)
    service_name               = optional(string)
    service_region             = optional(string)
    resource_configuration_arn = optional(string)
    service_network_arn        = optional(string)

    vpc_endpoint_type = optional(string, "Interface")
    auto_accept       = optional(bool)

    subnet_ids = optional(list(string), [])
    subnet_configuration = optional(list(object({
      subnet_id = string
      ipv4      = optional(string)
      ipv6      = optional(string)
    })), [])
    security_group_ids = optional(list(string), [])
    route_table_ids    = optional(list(string))

    private_dns_enabled = optional(bool)
    ip_address_type     = optional(string)
    dns_options = optional(object({
      dns_record_ip_type                             = optional(string)
      private_dns_only_for_inbound_resolver_endpoint = optional(bool)
      private_dns_preference                         = optional(string)
      private_dns_specified_domains                  = optional(list(string))
    }))

    policy_scope     = optional(string, "account")
    policy           = optional(string)
    policy_supported = optional(bool)

    tags = optional(map(string), {})

    timeouts = optional(object({
      create = optional(string)
      update = optional(string)
      delete = optional(string)
    }), {})
  }))
  default  = {}
  nullable = false

  validation {
    condition = alltrue([
      for endpoint in values(var.vpc_endpoints) : length([
        for given in [
          endpoint.service != null, endpoint.service_name != null, endpoint.resource_configuration_arn != null, endpoint.service_network_arn != null
        ] : given if given
      ]) == 1
    ])
    error_message = "Each endpoint needs exactly one of service, service_name, resource_configuration_arn and service_network_arn."
  }

  validation {
    condition     = alltrue([for endpoint in values(var.vpc_endpoints) : endpoint.service == null ? true : can(regex("^[a-z0-9][a-z0-9._-]*$", endpoint.service)) && !startswith(endpoint.service, "com.")])
    error_message = "service is the short name in lowercase, such as ssm or ecr.dkr. A full name, such as com.amazonaws.eu-west-2.ssm, goes in service_name."
  }

  validation {
    condition     = alltrue([for endpoint in values(var.vpc_endpoints) : can(regex("^vpc-[0-9a-f]+$", endpoint.vpc_id))])
    error_message = "vpc_id must be the id of a VPC, such as vpc-0123456789abcdef0."
  }

  validation {
    condition     = alltrue([for endpoint in values(var.vpc_endpoints) : contains(["Gateway", "GatewayLoadBalancer", "Interface", "Resource", "ServiceNetwork", "Tunnel"], endpoint.vpc_endpoint_type)])
    error_message = "vpc_endpoint_type must be Interface, Gateway, GatewayLoadBalancer, Resource, ServiceNetwork or Tunnel."
  }

  validation {
    condition = alltrue([
      for endpoint in values(var.vpc_endpoints) :
      contains(["Resource", "Tunnel"], endpoint.vpc_endpoint_type) ? endpoint.resource_configuration_arn != null :
      endpoint.vpc_endpoint_type == "ServiceNetwork" ? endpoint.service_network_arn != null :
      endpoint.resource_configuration_arn == null && endpoint.service_network_arn == null
    ])
    error_message = "A Resource or Tunnel endpoint takes resource_configuration_arn, a ServiceNetwork endpoint takes service_network_arn, and every other type takes service or service_name."
  }

  validation {
    condition     = alltrue([for endpoint in values(var.vpc_endpoints) : endpoint.vpc_endpoint_type != "Interface" || length(endpoint.subnet_ids) + length(endpoint.subnet_configuration) > 0])
    error_message = "An Interface endpoint needs at least one subnet, in subnet_ids or subnet_configuration."
  }

  validation {
    condition     = alltrue([for endpoint in values(var.vpc_endpoints) : endpoint.vpc_endpoint_type != "Interface" || length(endpoint.security_group_ids) > 0])
    error_message = "An Interface endpoint needs at least one security group in security_group_ids that lets in TCP 443 from whatever calls the service. Without one AWS attaches the VPC's default security group."
  }

  validation {
    condition = alltrue([
      for endpoint in values(var.vpc_endpoints) : endpoint.vpc_endpoint_type != "Gateway" || (
        length(endpoint.subnet_ids) + length(endpoint.subnet_configuration) + length(endpoint.security_group_ids) == 0 && (endpoint.private_dns_enabled == null ? true : !endpoint.private_dns_enabled)
      )
    ])
    error_message = "A Gateway endpoint takes no subnets, no security groups and no private DNS. It works through route_table_ids."
  }

  validation {
    condition     = alltrue([for endpoint in values(var.vpc_endpoints) : endpoint.vpc_endpoint_type == "Gateway" || endpoint.route_table_ids == null])
    error_message = "Only a Gateway endpoint takes route_table_ids. The others work through subnets."
  }

  validation {
    condition     = alltrue([for endpoint in values(var.vpc_endpoints) : length(endpoint.subnet_ids) == 0 || length(endpoint.subnet_configuration) == 0])
    error_message = "subnet_configuration names its own subnets, so an endpoint takes subnet_ids or subnet_configuration, not both."
  }

  validation {
    condition     = alltrue(flatten([for endpoint in values(var.vpc_endpoints) : [for subnet in endpoint.subnet_configuration : subnet.ipv4 != null || subnet.ipv6 != null]]))
    error_message = "Each entry of subnet_configuration needs the address the endpoint takes in that subnet, in ipv4, ipv6 or both. To let AWS choose the addresses, use subnet_ids."
  }

  validation {
    condition = alltrue(flatten([
      for endpoint in values(var.vpc_endpoints) : [
        for id in concat(endpoint.subnet_ids, [for subnet in endpoint.subnet_configuration : subnet.subnet_id]) : can(regex("^subnet-[0-9a-f]+$", id))
      ]
    ]))
    error_message = "A subnet must be given by its id, such as subnet-0123456789abcdef0."
  }

  validation {
    condition     = alltrue(flatten([for endpoint in values(var.vpc_endpoints) : [for id in endpoint.security_group_ids : can(regex("^sg-[0-9a-f]+$", id))]]))
    error_message = "security_group_ids must be ids of security groups, such as sg-0123456789abcdef0."
  }

  validation {
    condition     = alltrue(flatten([for endpoint in values(var.vpc_endpoints) : endpoint.route_table_ids == null ? [] : [for id in endpoint.route_table_ids : can(regex("^rtb-[0-9a-f]+$", id))]]))
    error_message = "route_table_ids must be ids of route tables, such as rtb-0123456789abcdef0."
  }

  validation {
    condition     = alltrue([for endpoint in values(var.vpc_endpoints) : contains(["account", "organization", "full_access"], endpoint.policy_scope)])
    error_message = "policy_scope must be account, organization or full_access."
  }

  validation {
    condition     = alltrue([for endpoint in values(var.vpc_endpoints) : endpoint.policy_scope != "organization" || var.organization_id != null])
    error_message = "policy_scope = \"organization\" needs organization_id, the id of the AWS organisation whose accounts get through."
  }

  validation {
    condition     = alltrue([for endpoint in values(var.vpc_endpoints) : endpoint.policy == null ? true : can(jsondecode(endpoint.policy))])
    error_message = "policy must be a JSON document, such as the json of an aws_iam_policy_document. For a policy that lets everybody through, use policy_scope = \"full_access\"."
  }

  validation {
    condition     = alltrue([for endpoint in values(var.vpc_endpoints) : contains(["Gateway", "Interface"], endpoint.vpc_endpoint_type) || endpoint.policy == null])
    error_message = "Only a Gateway or an Interface endpoint has a policy."
  }
}
