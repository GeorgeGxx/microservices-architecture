# AWS Cloud Infrastructure & Terraform Guide

> **Scope:** AWS infrastructure design and Terraform operations for `microservices-architecture`. AWS is the only cloud target for this project. See [Cloud Deployment Status](./CLOUD_DEPLOYMENT_STATUS.md) before any cloud operation.

## Current repository state

Terraform roots are `terraform/environments/aws`, `aws-ec2-compact`, `aws-ecs-fargate`, `rosa-hcp`, and `local-minikube`. AWS describes the intended cloud architecture, but checked-in Terraform and GitOps files do not establish that cloud resources currently exist. Cloud applies and GitOps releases remain gated.

| Root | Intended use | Operational status |
|---|---|---|
| `aws` | EKS and AWS managed services | Cloud target; plan/apply require explicit workflow dispatch, reviewed state/backend, credentials, and approvals. |
| `aws-ecs-fargate` | Compact serverless AWS option | Alternative design; not an active deployment. |
| `aws-ec2-compact` | Single-node/compact AWS option | Alternative design; not an active deployment. |
| `rosa-hcp` | ROSA HCP production target | Separate Terraform state and manual apply; see the [ROSA deployment guide](../rosa-deployment.md). Not provisioned or bootstrapped yet. |
| `local-minikube` | Local cluster support | Local development and validation. |

## AWS Terraform workflow

Run only after confirming the account, backend, workspace, and target environment with the infrastructure owner. The GitHub workflow is the controlled entry point; inspect its plan artifact before approving any apply. Do not run an apply using placeholder backend configuration or assume that a plan is harmless if credentials point to a live account.

Typical local static checks (no cloud credentials or apply):

```powershell
terraform -chdir=terraform/environments/aws fmt -check -recursive
terraform -chdir=terraform/environments/aws init -backend=false -input=false
terraform -chdir=terraform/environments/aws validate
```

For an actual plan, first configure the approved remote backend and environment-specific inputs, then use the repository's gated [Terraform AWS workflow](../../.github/workflows/terraform-aws.yml). Review resource replacement/deletion, state lineage, cost, security groups, IAM/OIDC, and data recovery before any apply.

## AWS architecture and recovery

The AWS design uses environment-specific Terraform inputs, EKS and managed services in `terraform/modules/aws/`, plus the separate ROSA HCP root. EKS production dual-dataplane resources are a target topology, not evidence of provisioned clusters. Argo CD and OpenShift GitOps manifests describe desired state; synchronization is gated by environment and repository configuration.

Use the [disaster recovery strategy](./DISASTER_RECOVERY_STRATEGY.md) and [service rollback runbook](../02-operations/INCIDENT_RECOVERY_AND_SERVICE_ROLLBACK.md) for recovery. The documented RTO/RPO values are objectives unless a drill has measured and recorded them.

## Provider scope

This repository maintains AWS infrastructure roots only. Local development uses Minikube and Docker Compose.
