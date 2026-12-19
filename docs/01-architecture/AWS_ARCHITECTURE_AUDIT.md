# AWS Architecture Audit — Current Scope and Historical Findings

> **Current status reviewed:** 2026-11-28. This repository targets AWS and local development with Docker Compose/Minikube. Cloud deployment is gated; this review did not inspect cloud accounts, Terraform state, or live clusters. See [Cloud Deployment Status](./CLOUD_DEPLOYMENT_STATUS.md).

## Current platform boundary

| Platform | Repository role | Evidence in current tree | Deployment status |
|---|---|---|---|
| AWS | Cloud target | EKS Terraform root, separate ROSA HCP root, GitHub Actions, Argo CD, and OpenShift GitOps definitions | Gated; checked-in code does not prove live resources. |
| Docker Compose / Minikube | Local development and validation | Compose and local Terraform root | Available locally. |

## Audit scope and findings

Older audit snapshots and architecture notes may describe cloud providers outside the current repository boundary. They are historical context only and must not be read as current deployment status. This review reconciles current documentation with checked-in AWS Terraform, GitHub Actions, and Argo CD configuration; it did not inspect cloud accounts or live clusters.

The AWS targets include EKS and ROSA HCP; compact EC2 and ECS/Fargate remain optional Terraform patterns, not active deployment paths. Applications and Terraform are guarded by workflow and environment controls. Verify current workflow conditions and live repository settings before any cloud operation.

## Current AWS scope

This project targets AWS. Local development uses Docker Compose and Minikube. The AWS target is not evidence that resources are provisioned or that cloud deployment is enabled.

## Next controls before cloud promotion

Confirm account ownership, backend/state and workspace, IAM/OIDC, network and secret delivery, image digest/provenance, backup/restore, budget limits, Argo CD cluster registration, and environment approvals. Review the exact Terraform plan and Helm diff. Record successful restore and deployment drills before treating recovery objectives as measured guarantees.
