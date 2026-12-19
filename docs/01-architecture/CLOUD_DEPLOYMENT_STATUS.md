# Cloud Deployment Status — `microservices-architecture`

Last reviewed: 2026-11-28

## Decision summary

| Topic | Current repository position |
|---|---|
| Cloud provider retained for this project | AWS |
| Local development and validation | Docker Compose and Minikube; GitHub Actions CI on `develop` |
| Cloud infrastructure code | AWS Terraform roots: `aws`, `aws-ec2-compact`, `aws-ecs-fargate`, and `rosa-hcp` |
| AWS Kubernetes targets | Amazon EKS and Red Hat OpenShift Service on AWS (ROSA HCP) |
| Cloud deployment status | EKS staging/production synchronization requires `ENABLE_CLOUD_DEPLOY`. ROSA infrastructure and service deployment are manual workflows; Terraform apply and production service sync use the protected `rosa-production` environment. |
| Cloud deployment posture | AWS deployment remains gated; cloud credentials, GitHub environment protection, ROSA prerequisites, and live resources have not been verified. |

The source of truth for the current AWS design is [`AWS_CLOUD_INFRASTRUCTURE.md`](./AWS_CLOUD_INFRASTRUCTURE.md), [`rosa-deployment.md`](../rosa-deployment.md), the Terraform roots, and the GitHub Actions workflows. The actual cloud account, resources, credentials, environment protection, and latest deployment state have not been verified. A Terraform plan or a checked-in Application manifest does not prove that infrastructure is provisioned or deployed.

## Deployment gates

- Service workflows on `develop` run CI and do not publish a release image unless the release input is explicitly enabled.
- Staging/production GitOps sync requires a published image, an explicit deploy input, and `ENABLE_CLOUD_DEPLOY=true`; production also retains its GitHub environment approval.
- The AWS Terraform workflow is manually dispatched. Review its plan artifact and environment approval before any apply.
- ROSA Terraform uses an isolated state key and explicit private subnets. Its manual plan/apply workflow needs RHCS authentication, GitHub OIDC access, and ROSA prerequisites configured first.
- ROSA service releases are manual, digest-based, signature-verified, and gated by the protected `rosa-production` environment. OpenShift GitOps must be installed and the ROSA Argo CD Application bootstrapped before the first deployment.
- References to other providers are historical decision context, not supported deployment instructions.

## Reactivation checklist

Before enabling a cloud deployment, verify account ownership, Terraform backend/state and workspace, AWS IAM/OIDC trust, the selected EKS or ROSA target, managed data services, Argo CD registration and access, image digests, secrets, cost controls, backup/restore, and environment approval rules. For ROSA also validate subnet topology, arbitrary-UID image compatibility, GitOps operator access, and its cost profile. Run and review a fresh plan and rendered Helm manifests. Do not set deployment variables or approve an apply as part of documentation work.
