# ADR-009: Terraform for AWS Infrastructure as Code

- **Status:** Accepted; scope reviewed 2026-11-28.
- **Original decision date:** 2026-03-15.
- **Current scope:** AWS cloud target and local Minikube for `microservices-architecture`.

## Context

Terraform provides declarative infrastructure, reusable modules, reviewed plans, state management, and static IaC validation. The repository boundary is AWS for cloud infrastructure and Minikube/Docker Compose for local development.

## Decision

Keep Terraform for infrastructure-as-code and static validation. The supported roots are AWS (`terraform/environments/aws`, `aws-ec2-compact`, and `aws-ecs-fargate`) and local Minikube (`terraform/environments/local-minikube`). Cloud-specific infrastructure for other products belongs in their own repositories.

AWS is a target, not evidence that infrastructure is provisioned. Terraform apply and GitOps deployment remain gated; follow [Cloud Deployment Status](../CLOUD_DEPLOYMENT_STATUS.md), use reviewed plans, and require environment approvals. Keep credentials and backend state out of source control.

## Alternatives considered

- AWS-native templates (CloudFormation).
- Terraform / OpenTofu with modular HCL.
- Pulumi with general-purpose languages.

Terraform was selected for its shared tooling, provider ecosystem, reviewed plans, and policy scanning.
