output "dns_names" {
  description = "Map of endpoint name to its regional DNS name."
  value       = module.vpc_endpoint.dns_names
}

output "ids" {
  description = "Map of endpoint name to id."
  value       = module.vpc_endpoint.ids
}

output "preset_endpoint_counts" {
  description = "Map of preset label to how many endpoints it makes, and how many of the hourly price they are billed."
  value       = module.vpc_endpoint.preset_endpoint_counts
}

output "security_group_ids" {
  description = "Map of security group name to id: the one group of the endpoints."
  value       = module.security_group.ids
}

output "service_names" {
  description = "Map of endpoint name to the full name of its service."
  value       = module.vpc_endpoint.service_names
}
