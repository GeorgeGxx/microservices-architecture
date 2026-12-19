locals {
  cluster_prefix = "msa-rosa-prod"
}

# Uses the Red Hat maintained ROSA HCP module for account roles, OIDC config,
# operator roles and cluster creation. The VPC is supplied explicitly so ROSA
# cannot silently create networking outside the reviewed network boundary.
module "rosa_hcp" {
  source  = "terraform-redhat/rosa-hcp/rhcs"
  version = "1.7.7"

  cluster_name           = var.cluster_name
  openshift_version      = var.openshift_version
  aws_region             = var.aws_region
  aws_subnet_ids         = var.private_subnet_ids
  aws_availability_zones = var.availability_zones
  replicas               = 3
  compute_machine_type   = var.compute_machine_type
  private                = true

  create_account_roles  = true
  account_role_prefix   = local.cluster_prefix
  create_oidc           = true
  managed_oidc          = true
  create_operator_roles = true
  operator_role_prefix  = local.cluster_prefix

  delete_protection = true
}
