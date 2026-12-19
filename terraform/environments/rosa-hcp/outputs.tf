output "cluster_id" {
  description = "ROSA cluster identifier."
  value       = module.rosa_hcp.cluster_id
}

output "cluster_api_url" {
  description = "ROSA API endpoint."
  value       = module.rosa_hcp.cluster_api_url
}

output "cluster_console_url" {
  description = "ROSA console URL."
  value       = module.rosa_hcp.cluster_console_url
}

output "oidc_endpoint_url" {
  description = "Issuer URL for workload identity in the ROSA cluster."
  value       = module.rosa_hcp.oidc_endpoint_url
}
