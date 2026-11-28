# 📦 Immutable Production Helm Chart Releases & Canary Rollouts

> [!TIP]
> 🧭 **[Enterprise Platform Hub](../../README.md)** > **02. Operations** > `HELM_AND_CANARY.md`

The production chart is released as a versioned OCI artifact in GitHub Container Registry (GHCR), independent of image releases:

```text
oci://ghcr.io/georgegxx/helm-charts/microservices-umbrella:<Chart.yaml version>
```

---

## Release procedure

1. Use the current `version` in `deploy/helm/microservices-umbrella/Chart.yaml` for the first publication if it has never been released. For every later chart-content change, increment it using stable SemVer (`MAJOR.MINOR.PATCH`); never reuse a released version. The checked-in umbrella chart is currently `1.0.1`.
2. If Federation composition inputs changed, run `platform-minikube.ps1 compose-router` and commit the generated router config with the source change.
3. Merge the chart change to `master`.
4. Create and push the matching release tag. For the current `1.0.1` version:

   ```powershell
   git tag helm-v1.0.1
   git push origin helm-v1.0.1
   ```

   Future releases use the matching bumped version, such as `helm-v1.0.2`.

The `.github/workflows/helm-chart-release.yml` workflow builds dependencies from the committed `Chart.lock`, validates and renders production values, packages the umbrella chart, then publishes it to GHCR. A manual run is also available from `master` with the exact version from `Chart.yaml`.

The `production` GitHub Environment should require an authorized reviewer. The workflow uses the repository-scoped `GITHUB_TOKEN` with `packages: write`; no long-lived registry password is needed for publishing. GHCR packages are private by default. For Argo CD to pull a private package, configure read-only GHCR credentials in each Argo CD installation; never commit that credential. A public chart package can instead be made public in GitHub package settings if its contents are suitable for public access.

Argo CD is the AWS workload delivery controller. Configure its read-only GHCR credentials through the approved secret-management path; never commit registry credentials. The gated AWS delivery path deploys the immutable chart version published by GitHub Actions.

The AWS Terraform root reads the umbrella `Chart.yaml` and exposes chart-coordinate outputs for downstream release tooling. Terraform remains the owner of infrastructure; it does not create a second Helm release alongside Argo CD.

## Chart usage and workload identity

The umbrella chart is the supported full-stack deployment and creates its shared configuration resources and dedicated workload ServiceAccounts. The individual charts in `deploy/helm/charts/` can also be installed independently, but their services still expect the configured `microservices-config` ConfigMap and `microservices-secrets` Secret to exist in the release namespace. Each standalone service chart creates a dedicated ServiceAccount by default and disables automatic service-account token mounting at both the ServiceAccount and Pod levels. The umbrella chart keeps its centrally managed ServiceAccounts and also disables token mounting for its workloads. If a workload needs Kubernetes API access or cloud workload identity, configure that intentionally through its ServiceAccount and the target platform's identity integration.

## Immutability checks

- The release tag must point to a commit reachable from `master`, and its version must match `Chart.yaml` exactly.
- Re-publishing the same version and identical package bytes is an idempotent no-op.
- If that version already exists with different bytes, publication fails. Increment the chart version instead of overwriting it.
- The workflow downloads the published artifact and compares its SHA-256 with the package built from the release commit.

Current Argo CD Applications still source the umbrella chart from Git branches. Publishing to GHCR does not silently change their source; migrating a production Application to OCI requires configuring GHCR read access and pinning `targetRevision` to the released version. This keeps current deployments safe until that migration is explicitly configured and validated.
