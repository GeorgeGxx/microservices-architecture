# AWS Identity Federation and Secrets Governance

> **Scope:** AWS is the only cloud target in this repository. AWS identity resources are design/configuration evidence; AWS deployment is gated and live resources have not been verified. Local development uses Docker Compose and Minikube.

## GitHub Actions to AWS federation

GitHub Actions uses AWS OIDC (`sts.amazonaws.com`) through `terraform/modules/aws/oidc_github` for the EKS path and a dedicated assume-role setting for ROSA HCP. Trust must be scoped to the repository's plan/apply GitHub Environments; production apply and workload sync use the protected `rosa-production` environment. Review the AWS role trust policy and confirm required reviewers are configured in GitHub before running either workflow.

## EKS workload identity

The AWS Terraform design defines OIDC-backed IAM roles for EKS service accounts. The primary and optional secondary production data planes have separate load-balancer-controller roles. Grant each workload only the permissions it needs, and verify the exact role ARN and cluster OIDC issuer from the reviewed Terraform plan before deployment.

ROSA HCP uses its own cluster OIDC configuration and operator roles from the pinned Red Hat Terraform module. Do not reuse EKS IRSA role assumptions for ROSA workloads; configure workload identity against the ROSA cluster issuer when a service requires AWS API access.

## Secrets and encryption

- HashiCorp Vault can issue short-lived PostgreSQL credentials for the service databases through the configured database roles and Vault Agent/ESO integration.
- The AWS target uses AWS KMS and service integrations for encryption at rest and secret access. Keep key policies, IAM roles, and service account bindings least-privileged.
- Local Compose and Minikube workflows use their local Vault configuration. Never copy development tokens or generated secrets into Git or cloud configuration.

## Operational checks

Before a cloud change, verify the AWS account, GitHub OIDC subject, Terraform state, target cluster issuer, IAM trust, secret-store configuration, and production reviewer. Treat a manifest or Terraform module as intended configuration, not proof of a live AWS deployment.
