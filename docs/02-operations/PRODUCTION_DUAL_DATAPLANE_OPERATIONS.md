# AWS Production Dual-Dataplane Operations

> **Status:** AWS-targeted operating design; not evidence that production infrastructure is provisioned. Cloud deployment remains gated. See [Cloud Deployment Status](../01-architecture/CLOUD_DEPLOYMENT_STATUS.md).

## Intended topology

The AWS Terraform root contains an intended dual-dataplane production design. Confirm cluster identifiers, region, account, data services, and Argo CD registration from the approved account and current Terraform plan. Do not infer active resources from example names.

## Delivery and approval controls

- GitHub Actions is this repository's current delivery system; there are no current Azure DevOps or Bitbucket cloud deployment pipelines here.
- Image publication, GitOps synchronization, and Terraform apply are separately gated.
- Preserve the GitHub production environment's manual approval.
- The current Argo CD apps use the shared umbrella chart. For a single-service incident, use the service-scoped rollback that restores only that service image override; do not roll back the whole umbrella revision.

## Pre-deployment checklist

Verify account identity, both target applications/clusters, shared services, secret delivery, backup/restore evidence, signed image digest, Helm rendering/policy, migration compatibility, and cost. Review the exact plan/diff and obtain the environment approval before sync/apply. No cloud rollout has been verified by this documentation audit.

For incident handling, follow the [service rollback and recovery runbook](./INCIDENT_RECOVERY_AND_SERVICE_ROLLBACK.md). RTO/RPO values elsewhere are targets until measured in a documented drill.
