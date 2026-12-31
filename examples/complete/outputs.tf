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

output "service_names" {
  description = "Map of endpoint name to the full name of its service."
  value       = module.vpc_endpoint.service_names
}
