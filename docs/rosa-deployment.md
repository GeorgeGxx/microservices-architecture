# AWS ROSA deployment

ROSA is an additional AWS production target. It reuses the existing service
builds, Docker Hub image digests, Helm umbrella chart, Semgrep/Trivy controls,
and GitHub Actions manual approval model. The EKS deployment and its Terraform
state remain independent.

## Infrastructure prerequisites

- An AWS account enabled for ROSA HCP and a Red Hat Cluster Manager token.
- Three private subnets in separate availability zones, already prepared for
  ROSA HCP networking. Supply their IDs and matching AZs as GitHub repository
  variables; this stack deliberately does not create or modify a VPC.
- An S3 backend bucket and DynamoDB lock table matching the dedicated backend
  configuration in `terraform/environments/rosa-hcp/versions.tf`.
- The GitHub OIDC provider and a narrowly scoped AWS role trusted for this
  repository's `rosa-production` GitHub environment. That role must be allowed
  to manage the ROSA HCP account/operator IAM roles, OIDC resources, and cluster
  resources used by the pinned Red Hat module. Set its ARN as
  `AWS_ROSA_TERRAFORM_ROLE_TO_ASSUME` (secret or repository variable).
- GitHub environment `rosa-production-plan` without reviewers, plus the
  protected `rosa-production` environment with required reviewers. The AWS
  OIDC role trust must permit the `rosa-production-plan` and `rosa-production`
  environment subjects for this repository.
- Repository secret `RHCS_TOKEN`; repository variables `ROSA_OPENSHIFT_VERSION`,
  `ROSA_PRIVATE_SUBNET_IDS_JSON` (JSON array), and
  `ROSA_AVAILABILITY_ZONES_JSON` (JSON array). Choose an OpenShift version
  currently supported for ROSA in the selected AWS region.

Run **ROSA HCP Terraform** with `plan` first. Review its one-day plan artifact.
Run it again with `apply` only after that review; the apply job waits at the
protected environment. The ROSA state key is isolated from the EKS workspaces.
No apply is automatic.

## OpenShift GitOps bootstrap

Install the Red Hat OpenShift GitOps operator through the cluster's approved
operator process, create/configure its Argo CD instance and access to the
`production` namespace, then apply `argocd/application-rosa-prod.yaml`. Keep the
Argo CD API reachable only from the controlled GitHub runner path. Configure
`ROSA_ARGOCD_SERVER` and a least-privilege `ROSA_ARGOCD_AUTH_TOKEN` secret.
The Argo CD Application has automated sync disabled. The GitHub deploy workflow
is the only application sync path and is protected by the same
`rosa-production` environment approval.

For each deployment, publish the service through its existing CI pipeline,
confirm the resulting image is signed, then run **Deploy service to ROSA through
OpenShift GitOps** with that service and the published `sha256:` digest. The
workflow verifies the Cosign signature, updates only that service's image
digest, syncs Argo CD, and waits for healthy status. It does not rebuild images
or grant GitHub cluster-admin credentials.

## OpenShift compatibility boundary

The ROSA values profile layers on the existing production AWS values and
removes fixed numeric UIDs from application pod security contexts so the
namespace's restricted SCC can assign an allowed UID. `runAsNonRoot`, the
RuntimeDefault seccomp profile, and container hardening remain in force. The
profile disables the embedded GlitchTip and MLOps stacks until their images and
storage paths are verified with arbitrary OpenShift UIDs. Validate image write
paths and startup behavior in a non-production ROSA namespace before enabling
those components or promoting production traffic.
