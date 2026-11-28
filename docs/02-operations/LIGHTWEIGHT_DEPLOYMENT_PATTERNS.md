# 🚀 Lightweight & Cost-Optimized Deployment Patterns

> [!TIP]
> 🧭 **[Enterprise Platform Hub](../../README.md)** > **02. Operations** > `LIGHTWEIGHT_DEPLOYMENT_PATTERNS.md`

While AWS EKS provides scalability and advanced traffic engineering (Istio, KEDA, GitOps), they introduce baseline overhead (~$73/mo fixed EKS control plane cost + multi-node pools).

For startups, pilot environments, demos, staging tiers, or cost-conscious organizations, this guide introduces **two production-ready lightweight deployment alternatives**:

```mermaid
graph TD
    subgraph "Option 1: Full Enterprise Kubernetes (EKS / Minikube)"
        EKS[Amazon EKS Cluster / Istio / KEDA / NLB]
        EKS --> Costs1["~$180 - $450 / month"]
    end

    subgraph "Option 2: Serverless Containers (AWS ECS + Fargate)"
        ECS[AWS ECS Fargate + Layer-4 NLB + Service Connect]
        ECS --> Costs2["~$60 - $120 / month (Zero EKS fee, No ALB)"]
    end

    subgraph "Option 3: Compact Single-Host (EC2 + Ansible)"
        EC2[Single EC2 t3.xlarge + Docker Compose + Systemd]
        EC2 --> Costs3["~$35 - $60 / month"]
    end
```

---

## 📊 Deployment Pattern Comparison Matrix

| Architectural Dimension | Pattern A: AWS ECS + Fargate | Pattern B: Compact EC2 + Ansible | Baseline: Kubernetes (EKS) |
| :--- | :--- | :--- | :--- |
| **Target Scale** | Small-to-Medium (1 - 50 RPS) | Small / PoC / Staging (< 20 RPS) | Enterprise (> 1,000 RPS) |
| **Estimated Monthly Cost** | **$60 - $120 USD** | **$35 - $60 USD** | $180 - $450 USD |
| **Control Plane Fee** | **$0.00** (Serverless) | **$0.00** (Direct OS) | $73.00 USD/mo (AWS EKS fee) |
| **Load Balancer Strategy** | **Layer-4 NLB** (ALB excluded) | Direct Elastic IP / Host Port | **Layer-4 NLB** fronting Istio Ingress |
| **Server Maintenance** | Zero (Serverless Tasks) | OS managed via Ansible playbooks | Kubernetes node patching & upgrades |
| **Service Discovery** | AWS ECS Service Connect (Cloud Map) | Docker Bridge Network (`internal-net`) | CoreDNS + Istio Envoy Sidecars |
| **Autoscaling** | ECS Task Autoscaling (CPU/RAM) | Vertical (Resize EC2) or scale Compose | KEDA (Kafka Lag + Prometheus RPS) |
| **IaC & Tooling** | 100% HashiCorp Terraform | Terraform + Ansible Playbooks | Terraform + Helm + ArgoCD |

> [!IMPORTANT]
> **Why Application Load Balancers (ALB) Are Completely Excluded:**
> ALBs introduce redundant Layer-7 parsing, higher recurring LCU charges, and lack native raw TCP/mTLS passthrough. The platform standardizes exclusively on **AWS Network Load Balancers (NLB - Layer 4)** to deliver ultra-low latency TCP passthrough, delegating all HTTP routing, GraphQL federation, and TLS termination cleanly to the container layer (Cosmo Router, Istio, or Nginx).

---

## ☁️ Pattern A: Serverless Containers with AWS ECS & Fargate

Located in [`terraform/environments/aws-ecs-fargate/`](../../terraform/environments/aws-ecs-fargate/).

### Key Features:
* **Zero Node Management:** AWS handles host provisioning, patching, and container runtime security.
* **Network Load Balancer (NLB):** High-performance Layer-4 TCP entrypoint directing port 80 to the Frontend and port 8080 to the Cosmo Router GraphQL Supergraph, eliminating ALB billing fees.
* **ECS Service Connect:** Native private mesh routing inter-service requests (e.g., `orders-service.microservices.local:8003`) without needing an external Consul or Eureka server.
* **Centralized Telemetry:** Integrated AWS CloudWatch Container Insights.

### Deployment Commands:
```powershell
# 1. Navigate to the ECS Fargate directory
cd terraform/environments/aws-ecs-fargate

# 2. Initialize Terraform
terraform init

# Set these to the exact 40-character Git SHA tags published in Docker Hub.
# Each image is built by its own service workflow, so the SHAs can differ.
$env:TF_VAR_cosmo_router_image_tag = "<cosmo-router-git-sha>"
$env:TF_VAR_frontend_image_tag = "<frontend-git-sha>"

# 3. Plan and apply
terraform plan -out=tfplan
terraform apply tfplan
```

### Outputs:
* `nlb_dns_name`: Public TCP Network Load Balancer endpoint URL to access the storefront and GraphQL supergraph.
* `ecs_cluster_arn`: Amazon Resource Name for the provisioned ECS cluster.

---

## 💻 Pattern B: Single-Node Compact Host with Terraform & Ansible

Located in [`terraform/environments/aws-ec2-compact/`](../../terraform/environments/aws-ec2-compact/) and [`ansible/`](../../ansible/).

This pattern provisions a single high-performance EC2 instance (e.g. `t3.xlarge` with 4 vCPUs and 16 GB RAM) and orchestrates all 10 microservices containers via **Docker Compose** managed by **Ansible** and **systemd**.

### Key Features:
* **Ultra-Low Cost:** Runs the complete stack (Keycloak, Postgres, Kafka KRaft, Redis, Cosmo Router, Frontend, and 4 Spring Boot microservices) on a single reserved or spot instance for as low as $35/month.
* **Automated Hardening:** Ansible configures UFW firewall rules, non-root users, and updates system packages.
* **Automatic startup and container recovery:** systemd starts the Compose stack after host boot; Docker's `unless-stopped` restart policy recovers individual containers.
* **Continuous Multi-DB Initialization:** Automated PostgreSQL script (`init-dbs.sql`) creates all 4 isolated databases (`db_keycloak`, `ms_products`, `ms_orders`, `ms_inventory`) on first launch.

### Step-by-Step Deployment:

#### Step 1: Provision the EC2 Host via Terraform
```bash
cd terraform/environments/aws-ec2-compact
terraform init
terraform workspace select dev || terraform workspace new dev

# Restrict SSH and direct Router access to your administrator IP/CIDR.
export TF_VAR_admin_cidr="<your-public-ip>/32"

# Review the proposed infrastructure changes before applying them.
terraform plan -out=tfplan
terraform apply tfplan
```
> [!NOTE]
> Terraform exposes the assigned host address as an output. Generate a temporary Ansible inventory from that value; never write a workstation SSH key path or deployment host into tracked files.

#### Step 2: Execute the Ansible Configuration Playbook
```bash
cd ../../../ansible

# Prepare a deployment-specific environment file outside version control.
# Start from the example, replace every development credential, and set
# IMAGE_TAG to the immutable commit tag published for this release.
cp ../.env.example .env
chmod 600 .env
${EDITOR:-vi} .env

Install the pinned Ansible collection before running the playbook:
```bash
ansible-galaxy collection install -r requirements.yml

# Build a temporary inventory from Terraform output; supply the deploy key
# through a protected CI credential or ANSIBLE_PRIVATE_KEY_FILE.
export ANSIBLE_PRIVATE_KEY_FILE="/path/to/managed/deploy-key"
terraform -chdir=../terraform/environments/aws-ec2-compact output -raw public_ip > /tmp/compact-host
{
  printf '[microservices_hosts]\ncompact-node ansible_host=%s ansible_user=ubuntu\n\n' "$(cat /tmp/compact-host)"
  printf '[microservices_hosts:vars]\nansible_python_interpreter=/usr/bin/python3\nadmin_cidr=%s\n' "$TF_VAR_admin_cidr"
} > /tmp/compact-inventory.ini

# Verify host connectivity
ansible -i /tmp/compact-inventory.ini microservices_hosts -m ping

# Run the playbook with the explicit local environment file. It will refuse to
# copy .env.example or any other file unless the operator provides its path.
MICROSERVICES_ENV_FILE="$PWD/.env" ansible-playbook -i /tmp/compact-inventory.ini playbooks/deploy-compact-stack.yml
```
The compact Compose template requires `IMAGE_TAG` and never follows `latest`. GitHub Actions blocks fixed CRITICAL Trivy vulnerabilities; HIGH findings and IaC configuration findings remain in audit mode, and Gitleaks blocks detected secrets.

#### Step 3: Verification & Health Checks
The playbook automatically runs post-deployment verification against Cosmo Router (`:8080/health`) and the Storefront (`:80`). You can also inspect running containers directly:
```bash
ssh -i "$ANSIBLE_PRIVATE_KEY_FILE" ubuntu@<PUBLIC_IP>
docker compose -f /opt/microservices/docker-compose.yml ps
```

---

## 🔄 Growth Path: Migrating from Compact to Full Kubernetes

When traffic or organizational complexity grows beyond a single host:
1. **Database Decoupling:** Migrate local containerized PostgreSQL to Amazon RDS Multi-AZ using AWS Database Migration Service (DMS).
2. **Event Stream Decoupling:** Point microservices to Amazon Managed Streaming for Apache Kafka (MSK).
3. **Switch from Minikube to the AWS target:** The application code, Dockerfiles, and Helm charts in `deploy/helm/charts/` remain reusable. AWS Terraform and Argo CD operations are gated; use the reviewed GitHub Terraform workflow and the approved GitOps path described in [Cloud Deployment Status](../01-architecture/CLOUD_DEPLOYMENT_STATUS.md). This guide does not claim that EKS is provisioned or that a workstation command alone enables cloud delivery.
