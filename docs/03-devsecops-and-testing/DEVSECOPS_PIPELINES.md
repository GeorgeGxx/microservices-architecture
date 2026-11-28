# AWS and Local DevSecOps Pipelines

> **Scope:** This guide describes the checked-in GitHub Actions, AWS-targeted Terraform, Argo CD, and local Minikube configuration in `microservices-architecture`. AWS deployment remains gated; no live AWS environment is asserted. See [Cloud Deployment Status](../01-architecture/CLOUD_DEPLOYMENT_STATUS.md).

## Delivery model

| Stage | Current mechanism | Scope |
|---|---|---|
| Pull request and service CI | GitHub Actions reusable service workflows | Build, tests, quality/security checks, and optional release actions configured by workflow inputs. |
| Local validation | `platform-minikube.ps1` and repository scripts | Docker Compose/Minikube, static checks, policy checks, and service-level validation. |
| AWS infrastructure | `.github/workflows/terraform-aws.yml` | Manual dispatch; plan/apply paths use explicit environment and production data-plane controls. |
| AWS workload delivery | GitHub Actions and `argocd/` manifests | Cloud synchronization requires explicit deployment configuration; production approval remains required. |

The repository's checked-in current delivery path is GitHub Actions plus Argo CD for AWS, with local Minikube workflows. References to other CI providers or cloud platforms in older records are historical context, not supported instructions for this repository.

## Security and quality controls

The service workflows and local checks use the configured tools and policy files in the repository. Treat workflow definitions as the source of truth for whether each check blocks a build; do not infer enforcement from this overview alone. Keep tool versions pinned or centrally managed, and review configuration changes together with workflow behavior.

For local commands and prerequisites, use the [Platform CLI Reference](../02-operations/PLATFORM_CLI_REFERENCE.md) and [Local Deployment](../02-operations/LOCAL_DEPLOYMENT.md). For current Terraform roots, state requirements, and approvals, use the [AWS Terraform Governance guide](../01-architecture/AWS_TERRAFORM_GOVERNANCE.md).

## AWS infrastructure workflow

The AWS Terraform workflow is manually dispatched. Its inputs select a workspace, action, and production data-plane scope. Review the generated plan artifact and the protected GitHub environment before approving a mutation. Automatic push, pull-request, and scheduled drift triggers remain disabled until the required AWS remote state is provisioned and verified.

Static Terraform validation does not require applying infrastructure. Do not treat a successful `fmt`, `init -backend=false`, `validate`, or plan as proof of a live AWS deployment.

## Workload promotion and rollback

Service image publication and cloud deployment are separate controls. The workflows require explicit release/deployment inputs and the configured cloud gate; production promotion also uses its protected environment approval. Argo CD desired state is version-controlled. Prefer reverting the approved Git change and allowing reconciliation for recovery; use an imperative rollback only as a documented operator recovery action.

Before re-enabling cloud delivery, verify the AWS account, Terraform backend and state lineage, IAM/OIDC trust, EKS cluster registration, secret delivery, registry digests, backup/restore, cost controls, and production reviewers. Run a fresh plan and inspect the rendered Helm diff before approving any change.
