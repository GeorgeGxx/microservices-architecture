# Jenkins AWS Infrastructure and DevSecOps Pipeline

> [Enterprise Platform Hub](../../README.md) > 03. DevSecOps & Testing > `JENKINS_AWS_INFRASTRUCTURE_PIPELINE.md`

## Deployment ownership

| Delivery path | Owner | Scope |
|---|---|---|
| AWS EKS infrastructure | GitHub Actions + Terraform | `terraform/environments/aws`; remote state, reviewed plan artifacts, environment approvals, and OIDC credentials |
| AWS EKS applications | GitHub Actions + Argo CD | GitOps application synchronization from the configured Argo CD endpoint; Jenkins must not call EKS, Helm, or kubectl |
| AWS EC2 compact deployment | Jenkins + Terraform + Ansible | Intended target; an isolated remote state, separate Jenkins agent/target, ephemeral inventory, and short-lived IAM access are required |
| AWS ECS/Fargate | Jenkins + Terraform | Intended target; currently the Terraform root defines only the frontend and Cosmo Router, and the Router image/configuration is not yet produced by the Jenkins release job |

## Current implementation status

Jenkins currently runs quality and security checks only. GitHub Actions is the sole publisher of the fixed Docker Hub release tags, avoiding two independent pipelines racing to create the same immutable tags. Jenkins does not yet have a Terraform plan/apply stage for the ECS/Fargate or EC2 roots, so the intended Jenkins AWS deployment path is not complete. Its former direct EKS/Helm deployment path has been removed.

GitHub Actions has a manual Terraform workflow for the EKS root and an Argo CD application delivery job. Cloud workflow execution depends on AWS OIDC trust, the pre-provisioned state bucket, configured Argo CD credentials/network access, and protected GitHub environments. Do not use long-lived AWS access keys.

The in-repository `oidc_github` role currently grants EKS describe and ECR permissions only. It is not sufficient for Terraform to manage the VPC, EKS, RDS, MSK, IAM, and remote state. The EKS Terraform workflow now requires the distinct `AWS_TERRAFORM_ROLE_TO_ASSUME` GitHub variable/secret; provision that role with scoped infrastructure and backend permissions before enabling cloud plans/applies. Do not broaden the application delivery role to administrator access.

## Terraform state and safety

The AWS roots use separate S3 object keys:

- EKS: `aws/microservices.tfstate` (workspace-scoped)
- ECS/Fargate: `aws/ecs-fargate/microservices.tfstate`
- EC2 compact: `aws/ec2-compact/microservices.tfstate`

All use S3 state encryption and locking. The EKS backend also configures DynamoDB locking, so both the bucket `georgegxx-msa-tfstate-prod` and table `georgegxx-msa-tflock-prod` must exist; the ECS/EC2 roots use S3 native lockfiles. Provision the bucket with public access blocked, versioning, encryption, and least-privilege access before initialization. Existing local state must be reviewed and migrated with `terraform init -migrate-state`; never create a fresh remote state and apply over existing AWS resources without reconciling/importing them first. For the EKS root, select the matching `dev`, `staging`, or `prod` workspace. ECS and EC2 deployments must also select an environment-specific workspace to prevent environments sharing the default state.

Every deployment stage should generate and archive a plan, require environment approval, and apply that exact plan file. Jenkins should assert the expected AWS account and role before Terraform or Ansible changes. EC2 Ansible inventory and SSH key material belong in the ephemeral Jenkins workspace/credentials store, not in tracked files or Terraform outputs.

## Required implementation before AWS deployment

1. Add Jenkins target/environment parameters for `ec2-compact` and `ecs-fargate`; reject all EKS targets.
2. Add `terraform init`, workspace selection, `plan -out`, review/approval, and `apply` stages using a dedicated state key and least-privilege IAM role.
3. For EC2, run Ansible only after Terraform apply using `terraform output -raw public_ip`, an ephemeral inventory, and a Jenkins SSH credential. Keep Jenkins controller/agent hosts separate from the application host.
4. For ECS/Fargate, publish or consume signed immutable image digests and wire them into task definitions. Publish and validate the Cosmo Router image plus its generated execution configuration before enabling apply. Expand the stack or explicitly document that this profile contains only frontend and Router. The current listeners serve plaintext TCP; production use needs a deliberate TLS termination design.
5. Avoid concurrent publishers for the same Docker Hub immutable tags. Select one canonical publisher or coordinate the release process across Jenkins and GitHub Actions.
6. Keep post-deployment smoke, contract, performance, and DAST checks target-specific and fail closed when endpoints or credentials are missing.

## Local validation

```bash
terraform fmt -check -recursive terraform/
terraform -chdir=terraform/environments/aws-ec2-compact init -backend=false
terraform -chdir=terraform/environments/aws-ec2-compact validate
terraform -chdir=terraform/environments/aws-ecs-fargate init -backend=false
terraform -chdir=terraform/environments/aws-ecs-fargate validate
```

These commands validate configuration only. They do not contact AWS or apply infrastructure.
