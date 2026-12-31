output "dns_names" {
  description = "Map of endpoint name to its regional DNS name."
  value       = module.vpc_endpoint.dns_names
}

output "ids" {
  description = "Map of endpoint name to id."
  value       = module.vpc_endpoint.ids
}
