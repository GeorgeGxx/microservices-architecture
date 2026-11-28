# Platform CLI Reference — AWS and Minikube

This repository has one operator entry point, [`platform-minikube.ps1`](../../platform-minikube.ps1), with local Minikube commands and AWS-specific operations. The script accepts AWS as the only cloud provider for Terraform and cloud-cluster actions. Cloud operations remain gated; review [Cloud Deployment Status](../01-architecture/CLOUD_DEPLOYMENT_STATUS.md) and [AWS Terraform Governance](../01-architecture/AWS_TERRAFORM_GOVERNANCE.md) first.

## Local Minikube operations

```powershell
.\platform-minikube.ps1 help
.\platform-minikube.ps1 tools
.\platform-minikube.ps1 up -Build
.\platform-minikube.ps1 status
.\platform-minikube.ps1 doctor-minikube
.\platform-minikube.ps1 security-scan
.\platform-minikube.ps1 down
```

Use the script's `help` output for supported commands and switches. Commands such as `destroy`, Vault PKI rotation, and canary operations can alter or remove state; verify the selected target before running them.

## AWS cloud operations

The entry point exposes `plan`, `apply`, `status`, and related AWS actions. Confirm the command's supported parameters with `help`; provide the intended AWS environment and, for production Terraform changes, the required `-DataPlane` selection. Prefer the manually dispatched [GitHub Terraform AWS workflow](../../.github/workflows/terraform-aws.yml), whose plan artifact and environment approvals are reviewable.

Static validation only:

```powershell
terraform -chdir=terraform/environments/aws init -backend=false -input=false
terraform -chdir=terraform/environments/aws validate
```

Do not run cloud `apply`, `destroy`, `unlock`, or GitOps synchronization without confirming the account, workspace, target, plan, and approval. Keep the cloud opt-in and manual production approval controls intact.
