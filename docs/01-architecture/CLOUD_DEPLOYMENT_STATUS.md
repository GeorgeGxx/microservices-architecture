# Cloud Deployment Status — `microservices-architecture`

Last reviewed: 2026-11-28

## Decision summary

| Topic | Current repository position |
|---|---|
| Cloud provider retained for this project | AWS |
| Local development and validation | Docker Compose and Minikube; GitHub Actions CI on `develop` |
| Cloud infrastructure code | AWS Terraform roots: `aws`, `aws-ec2-compact`, and `aws-ecs-fargate` |
| Cloud deployment status | Not enabled by default. Staging and production GitOps synchronization requires the `ENABLE_CLOUD_DEPLOY` repository variable. AWS Terraform workflow is manually dispatched and performs changes only through its gated apply path. |
| Cloud deployment posture | AWS cloud deployment is gated and live resources have not been verified. |

The source of truth for the current AWS design is [`AWS_CLOUD_INFRASTRUCTURE.md`](./AWS_CLOUD_INFRASTRUCTURE.md), the Terraform roots, and the GitHub Actions workflows. The actual cloud account, resources, credentials, and latest deployment state have not been verified by this documentation review. A Terraform plan or a checked-in Application manifest does not prove that infrastructure is provisioned or deployed.

## Deployment gates

- Service workflows on `develop` run CI and do not publish a release image unless the release input is explicitly enabled.
- Staging/production GitOps sync requires a published image, an explicit deploy input, and `ENABLE_CLOUD_DEPLOY=true`; production also retains its GitHub environment approval.
- The AWS Terraform workflow is manually dispatched. Review its plan artifact and environment approval before any apply.
- References to other providers are historical decision context, not supported deployment instructions.

## Reactivation checklist

Before enabling an AWS cloud deployment, verify account ownership, Terraform backend/state and workspace, IAM/OIDC trust, EKS and managed data services, Argo CD cluster registration, image digests, secrets, cost controls, backup/restore, and environment approval rules. Run and review a fresh plan and rendered Helm manifests. Do not set the deployment variable or approve an apply as part of documentation work.
