# Historical Argo CD 3.6.1 Upgrade Record

> **Status: historical; do not use as an operational runbook.** The commands and versions from this 2026-11-06 migration have been retired. In particular, the old Helm chart `10.14.0` and Argo CD `v3.6.1` values do not describe the checked-in deployment configuration.

## Current deployment model

- Minikube and EKS use the pinned Argo CD and Helm chart versions in the [version compatibility matrix](../01-architecture/VERSION_COMPATIBILITY_MATRIX.md) and the [GitOps operations guide](./GITOPS_OPERATIONS.md).
- ROSA uses the OpenShift GitOps operator; it is not managed by the Minikube/EKS Helm release.
- Before any live upgrade, inspect the actual cluster, release owner, chart values, CRDs, and supported upgrade path. The old commands in this historical document are not safe to reuse against a current cluster.

The original decision and migration context are preserved in [ADR-014](../01-architecture/adr/014-argocd-3-6-and-backstage-idp.md). Use the current guides above for operational procedures.
