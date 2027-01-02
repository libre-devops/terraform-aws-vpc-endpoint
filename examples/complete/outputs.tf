output "dns_names" {
  description = "Map of endpoint name to its regional DNS name."
  value       = module.vpc_endpoint.dns_names
}

output "ids" {
  description = "Map of endpoint name to id."
  value       = module.vpc_endpoint.ids
}

output "network_interface_ids" {
  description = "Map of endpoint name to the ids of its network interfaces, one for each subnet."
  value       = module.vpc_endpoint.network_interface_ids
}

output "prefix_list_ids" {
  description = "Map of gateway endpoint name to the id of its prefix list."
  value       = module.vpc_endpoint.prefix_list_ids
}

output "preset_endpoint_counts" {
  description = "Map of preset label to how many endpoints it makes, and how many of the hourly price they are billed."
  value       = module.vpc_endpoint.preset_endpoint_counts
}

output "security_group_ids" {
  description = "Map of security group name to id. The one that ends in tasks is for the tasks."
  value       = module.security_group.ids
}

output "service_names" {
  description = "Map of endpoint name to the full name of its service."
  value       = module.vpc_endpoint.service_names
}
