# Git Branch and Environment Strategy — `microservices-architecture`

> **Provider scope:** AWS is the only cloud target in this repository. Local development uses Docker Compose/Minikube. See [Cloud Deployment Status](../01-architecture/CLOUD_DEPLOYMENT_STATUS.md).

## Branch and pipeline behavior

| Trigger / branch | Validation | Cloud effect |
|---|---|---|
| PR to `develop`, `staging`, or `master` | `Pull Request Validation` selects changed service tests and runs configuration checks; dependency/policy changes add security or infrastructure gates | No image publication or deployment. |
| Push to `develop` | Service CI, workflow validation, and repository scans | Does not imply AWS deployment. Minikube is the local target. |
| Manual SemVer release | Builds and publishes only selected services, with two-version Docker Hub retention | Image publication requires explicit inputs and does not itself deploy. |
| GitOps promotion | AWS Argo CD applications for dev/staging/production | Cloud sync requires explicit deployment configuration; production approval remains required. |
| Manual Terraform workflow | AWS infrastructure plan/apply | Apply is gated. Review account, backend, workspace, plan, cost, and environment approval first. |

## Approval controls

Keep the protected GitHub `production` environment gate on production synchronization. A successful CI run or image build is not deployment approval. Review the exact image digest, rendered values, migration compatibility, target account, and rollback path before approving a cloud operation.

Repository branch rules and environment reviewers are configured in GitHub, not fully represented by this file. Confirm live settings before treating them as enforcement.

## Cloud reactivation

Confirm AWS account and cost owner, Terraform backend/state and workspace, OIDC roles, cluster and managed-service readiness, Argo CD registration, secrets, backup/restore, and networking. Run static validation, render Helm, inspect a fresh Terraform plan, and ensure incident rollback is service-scoped. Enable only the approved deployment path.
