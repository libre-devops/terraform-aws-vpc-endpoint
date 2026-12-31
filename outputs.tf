output "arns" {
  description = "Map of endpoint name to ARN."
  value       = { for name, endpoint in aws_vpc_endpoint.this : name => endpoint.arn }
}

output "dns_entries" {
  description = "Map of endpoint name to its DNS names, each with the hosted zone it is in: the regional name, one for each Availability Zone, and the service's own name where private DNS is on."
  value       = { for name, endpoint in aws_vpc_endpoint.this : name => endpoint.dns_entry }
}

output "dns_names" {
  description = "Map of interface endpoint name to its regional DNS name, the first in dns_entries. It answers whether private DNS is on or not."
  value       = { for name, endpoint in aws_vpc_endpoint.this : name => try(endpoint.dns_entry[0].dns_name, null) if local.vpc_endpoints[name].vpc_endpoint_type == "Interface" }
}

output "ids" {
  description = "Map of endpoint name to id: what the aws:SourceVpce condition key takes in a bucket policy or a key policy."
  value       = { for name, endpoint in aws_vpc_endpoint.this : name => endpoint.id }
}

output "network_interface_ids" {
  description = "Map of endpoint name to the ids of its network interfaces, one for each subnet. Empty for a gateway endpoint."
  value       = { for name, endpoint in aws_vpc_endpoint.this : name => endpoint.network_interface_ids }
}

output "policies" {
  description = "Map of endpoint name to the policy the module gave it, as JSON. Null where the type or the service takes none, and then everything gets through."
  value       = local.policies
}

output "prefix_list_ids" {
  description = "Map of gateway endpoint name to the id of its prefix list, for a security group rule that lets traffic out to the service."
  value       = { for name, endpoint in aws_vpc_endpoint.this : name => endpoint.prefix_list_id if local.vpc_endpoints[name].vpc_endpoint_type == "Gateway" }
}

output "service_names" {
  description = "Map of endpoint name to the full name of its service. Null for an endpoint to a resource configuration or a service network."
  value       = { for name, endpoint in aws_vpc_endpoint.this : name => local.vpc_endpoints[name].service_name }
}

output "states" {
  description = "Map of endpoint name to its state. pendingAcceptance means that the owner of the service has to accept the connection first."
  value       = { for name, endpoint in aws_vpc_endpoint.this : name => endpoint.state }
}

output "vpc_endpoints" {
  description = "Map of endpoint name to the full endpoint resource."
  value       = aws_vpc_endpoint.this
}
