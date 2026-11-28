# Multi-Cloud Terraform Governance & State Management

## 1. Remote Backend & State Locking Architecture

Each cloud provider uses an isolated, encrypted remote backend with native state locking and workspace isolation (`dev`, `staging`, `prod`):

| Cloud Provider | Root Module | Backend Type | Encryption & Locking |
|---|---|---|---|
| **AWS** | `terraform/environments/aws` | `s3` (`georgegxx-msa-tfstate-prod`) | KMS encryption + DynamoDB lock table (`georgegxx-msa-tflock-prod`) |
| **Azure** | `terraform/environments/azure` | `azurerm` (Azure Blob Storage) | Microsoft-managed / Key Vault encryption + native Blob Lease locking |
| **GCP** | `terraform/environments/gcp` | `gcs` (Google Cloud Storage) | Cloud KMS encryption + native GCS object locking |

---

## 2. Workspace-to-Topology Governance

All three cloud roots resolve the active environment from `terraform.workspace` (`dev`, `staging`, `prod`):

- **`dev` Workspace:** Provisions 1 Kubernetes dataplane (`eks`, `aks`, `gke`) with cost-optimized node sizing and in-cluster stateful services for low-cost development.
- **`staging` Workspace:** Provisions 1 Kubernetes dataplane (`eks`, `aks`, `gke`) with managed PostgreSQL 18, managed Redis, managed Kafka/Event Hubs, and WAF/CDN edge routing.
- **`prod` Workspace:** Provisions **2 independent Kubernetes dataplanes** (`eks` + `eks_dp2`, `aks` + `aks_dp2`, `gke` + `gke_dp2`) sharing the production VPC/VNet and managed HA stateful backends with `deletion_protection = true`.

---

## 3. Production Destructive-Change Safeguards

1. **Provider-Level Safeguards:**
   - **AWS:** `deletion_protection = true` and `multi_az = true` on `module.rds_postgres`; `multi_az_enabled = true` on `module.elasticache_redis`; `IMMUTABLE` image tags on `module.ecr`.
   - **Azure:** `prevent_deletion_if_contains_resources = true` on `resource_group` and `purge_soft_delete_on_destroy = false` on `key_vault` in `terraform/environments/azure/versions.tf`; Zone-Redundant HA (`db_ha = true`) on `module.postgresql` with all 7 databases (`ms_products`, `ms_inventory`, `ms_orders`, `ms_payments`, `ms_fulfillment`, `ms_analytics`, `keycloak_db`).
   - **GCP:** `deletion_protection = var.environment == "prod"` on `google_container_cluster.this` (`terraform/modules/gcp/gke/main.tf`) and `prevent_destroy = true` + `REGIONAL` HA preconditions on `google_sql_database_instance.this` (`terraform/modules/gcp/cloudsql/main.tf`).
2. **Pipeline Plan Inspection Gate:**
   - Both `.github/workflows/terraform-aws.yml` and `azure-devops/templates/infra-stages.yml` inspect `terraform show -json tfplan` and block the pipeline if any `delete` action targets primary or secondary production Kubernetes dataplanes (`module.eks`, `module.eks_dp2`, `module.aks`, `module.aks_dp2`) or stateful databases unless `ALLOW_DESTRUCTIVE_TERRAFORM=true` is explicitly set by an authorized platform administrator.

---

## 4. Compact Application EC2 Host (`terraform/environments/aws-ec2-compact/`)

The compact EC2 root provisions an application host. Jenkins controller and build agents must be separate from this application target; Terraform does not create an ephemeral Ansible inventory as a tracked file.

| Environment | Config File | Instance Type | vCPU / RAM | Storage | Primary Purpose |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`dev`** | `dev.example.tfvars` | `t3.xlarge` | 4 vCPU / 16 GB | 50 GiB GP3 | Compact application integration host |
| **`staging`** | `staging.example.tfvars` | `t3.2xlarge` | 8 vCPU / 32 GB | 80 GiB GP3 | Application pre-production host |
| **`prod`** | `prod.example.tfvars` | `c6i.4xlarge` | 16 vCPU / 32 GB | 120 GiB GP3 | Compact application host; Jenkins should use separate compute |

### Key Governance Features:
1. **Ephemeral Ansible Inventory**: Terraform exports the EC2 address; deployment automation creates a short-lived inventory outside the repository. SSH key paths are supplied from the CI credential store, never stored in Terraform state.
2. **Strict Security Group Ingress**: Restricts SSH (`22`) and direct Router access (`8080`) to the administrator's `admin_cidr`; only storefront HTTP (`80`) is public. HTTPS is not opened until a TLS termination endpoint is configured.
3. **Separate Jenkins Compute**: This root provisions an application host only. Jenkins controllers and workers require separate infrastructure; WebSocket agent connections do not require exposing the legacy JNLP port (`50000`).
