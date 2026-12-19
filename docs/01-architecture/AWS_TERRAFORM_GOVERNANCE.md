# AWS Terraform Governance and State Management

> **Scope:** AWS Terraform roots (EKS, ROSA HCP, and optional compute patterns) and local Minikube. Cloud deployment remains gated; consult [Cloud Deployment Status](./CLOUD_DEPLOYMENT_STATUS.md). This guide describes checked-in configuration, not provisioned accounts or tested recovery behavior.

## Terraform roots

| Root | Target | State and execution |
|---|---|---|
| `terraform/environments/aws` | AWS EKS and managed services | Workspaces `dev`, `staging`, `prod`; confirm backend details from current AWS Terraform configuration and the approved GitHub workflow. |
| `terraform/environments/aws-ec2-compact` | Optional compact AWS host | Separate root; not the EKS deployment. |
| `terraform/environments/aws-ecs-fargate` | Optional AWS ECS/Fargate pattern | Separate alternative; not an active deployment. |
| `terraform/environments/rosa-hcp` | AWS ROSA HCP | Dedicated state key; manual plan and protected apply through `terraform-rosa-hcp.yml`. Requires prepared private subnets and RHCS authentication. |
| `terraform/environments/local-minikube` | Local Kubernetes | Local validation; no cloud account needed. |

Do not copy backend names or resource identifiers from old design notes. Confirm the backend configuration, workspace, AWS account, and state lineage from current Terraform and the authorized environment before initializing or planning.

## Change controls

- Static checks and a plan do not authorize infrastructure mutation.
- The EKS, optional compute, and ROSA Terraform workflows are manually dispatched. Review the corresponding plan artifact, target, and state before any protected apply.
- Production destructive actions are checked against protected resource prefixes; treat the guard as an additional control, not a replacement for plan review and environment approval.
- Never commit credentials, filled local backend secrets, Terraform state, or plan artifacts containing secret values.

## Production data-plane scope

The AWS root includes primary and secondary EKS resources in the `prod` design. The workflow requires an explicit data-plane selection for production. A single selection is intended to scope resources; `all` includes shared infrastructure. Read the workflow logic and plan output for the current selection before approving any change.

## Local checks

```powershell
terraform -chdir=terraform/environments/aws fmt -check -recursive
terraform -chdir=terraform/environments/aws init -backend=false -input=false
terraform -chdir=terraform/environments/aws validate
```

`init -backend=false` and `validate` are static/local checks. Use the workflow's configured backend and reviewed plan for cloud work; do not run `apply` from a workstation as an undocumented shortcut.
