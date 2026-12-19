# Enterprise Platform Version & Compatibility Matrix

This matrix serves as the single source of truth for pinned versions across all runtimes, GitOps control planes, DevSecOps scanners, infrastructure providers, and observability components.

> **Provider scope:** AWS is this repository's only cloud target; Docker Compose/Minikube are local. CI enforcement is through GitHub Actions. AWS cloud remains gated; see [Cloud Deployment Status](./CLOUD_DEPLOYMENT_STATUS.md).

## 1. GitOps, Kubernetes & Service Mesh Control Plane

| Component | Pinned Version | Helm Chart / Artifact | Target Environments | Verification Status |
|---|---|---|---|---|
| **Argo CD Application Version** | **`v3.6.6`** | `quay.io/argoproj/argocd:v3.6.6` | Minikube, AWS EKS | Pinned in current Helm values |
| **Argo CD Helm Chart** | **`10.20.12`** | `argo/argo-cd` | Minikube (`main.tf`), AWS EKS (`argocd-prod.yaml`) | Pinned in current Terraform and values |
| **OpenShift GitOps** | Operator-managed | Red Hat OpenShift GitOps operator | ROSA HCP | Operator channel/version is managed by the ROSA cluster; not pinned by this repository |
| **Helm CLI** | **`v4.3.1`** | `scripts/install-helm4.sh` | GitHub Actions | Verified |
| **OPA Gatekeeper** | **`v3.23.0`** | `gatekeeper/gatekeeper` | Minikube, AWS EKS target | Verified |
| **Istio Service Mesh (Ambient)** | **`v1.32.0`** | `istio/base`, `istiod`, `ztunnel` | Minikube, AWS EKS target | Verified |
| **KEDA Autoscaler** | **`v2.21.2`** | `kedacore/keda` | Minikube, AWS EKS target | Verified |

---

## 2. DevSecOps & Software Supply Chain Security Stack

| Tool | Pinned Version | Primary Responsibility | Configuration / Policy Path | CI/CD Enforcement |
|---|---|---|---|---|
| **Semgrep** | **`1.188.0`** | Static Application Security Testing (SAST) and Semgrep AppSec dashboard reporting | `devsecops/sast/semgrep/semgrep-rules.yaml` | GitHub Actions (`SEMGREP_APP_TOKEN` required for dashboard upload) |
| **Trivy** | **`v0.77.0`** | Container, FS, Dependency, IaC & CycloneDX SBOM | `devsecops/compliance/trivy/trivy.yaml` | GitHub Actions |
| **Gitleaks** | **`v8.30.1`** | Secrets Detection | `devsecops/sast/gitleaks/.gitleaks.toml` | GitHub Actions |
| **Conftest (OPA)** | **`v0.58.0`** | Pre-flight Kubernetes/Helm Rego Policy Gate | `devsecops/policies/conftest/kubernetes.rego` | GitHub Actions |
| **Sigstore Cosign** | **`v3.1.3`** | OCI image signature verification uses `cosign.pub`; provenance manifest verification uses `supply-chain-manifest.pub` | `devsecops/compliance/cosign/` | GitHub Actions |
| **SonarQube Cloud** | **`5.2.0.4988` / `npx`** | Code Quality, Coverage & Security Hotspots | Workflow & pipeline scanner steps | GitHub Actions |

---

## 3. Application Runtimes & Frameworks

| Workload | Language / Runtime | Framework | Base Container Image | Port |
|---|---|---|---|---|
| `frontend` | TypeScript / Node.js `24-alpine` | React `19` / Vite | `nginxinc/nginx-unprivileged:1.27-alpine` | `8080` |
| `cosmo-router` | Go | WunderGraph Cosmo Router `v0.386.3` | `ghcr.io/wundergraph/cosmo/router:0.386.3` | `8080` |
| `cosmo-router-config` | Node.js `24-alpine` | WunderGraph Cosmo CLI `wgc@0.137.0` (local supergraph composition) | `node:24-alpine` | Batch |
| `products-service` | Java `21` (Temurin) | Spring Boot `4.1.4` | `eclipse-temurin:21-jre-alpine` | `8004` |
| `orders-service` | Java `21` (Temurin) | Spring Boot `4.1.4` | `eclipse-temurin:21-jre-alpine` | `8003` |
| `inventory-service` | Java `21` (Temurin) | Spring Boot `4.1.4` | `eclipse-temurin:21-jre-alpine` | `8001` |
| `notification-service` | Java `21` (Temurin) | Spring Boot `4.1.4` | `eclipse-temurin:21-jre-alpine` | `8002` |
| `payments-service` | Go `1.27.4` | Gin `v1.12.0` / GORM | `gcr.io/distroless/static-debian12:nonroot` | `8085` |
| `fulfillment-service` | TypeScript / Node.js `24-alpine` | NestJS `12.2.0` / TypeORM | `node:24-alpine` | `8086` |
| `ai-service` | Python `3.12` | FastAPI `0.160.0` / LangGraph `0.3+` / MCP `1.3+` | `python:3.12-slim` | `8010` |
| `analytics-service` | Python `3.12` | FastAPI `0.160.0` / SQLAlchemy `2.0` | `python:3.12-slim` | `8087` |
| `demand-forecast` | Python `3.12` | FastAPI `0.160.0` / Scikit-Learn | `python:3.12-slim` | `8005` |
| `mlops-training` | Python `3.12` / Java `21` | PySpark `4.2.0` / MLflow `3.17.2` | `python:3.12-slim` | Batch |
| `backstage-idp` | TypeScript / Node.js `24` | Backstage `1.56.3` | `ghcr.io/backstage/backstage:1.56.3` | `7007` |

---

## 4. Infrastructure-as-Code & Observability Stack

| Component | Pinned Version | Notes |
|---|---|---|
| **Terraform Core** | `>= 1.10.0` (CI `1.16.2`) | AWS (`eks` + `eks_dp2`), ROSA HCP, `local-minikube` |
| **kube-prometheus-stack** | `89.2.2` | Prometheus `v3.14.0`, Grafana `13.2.3`, Alertmanager |
| **Grafana Loki / Tempo / Alloy** | `3.7.8` / `3.0.5` / `v1.21.0` | Unified LGTM telemetry pipeline |
| **OpenTelemetry Collector** | `0.159.0` | OTLP gRPC (`4317`) and HTTP (`4318`) |
| **Prometheus Blackbox Exporter** | `v0.29.0` | Synthetic endpoint probing |
| **Keycloak IAM** | `26.8.1` | Enterprise OIDC SSO (`microservices-realm`) |
| **Ollama Local LLM** | `0.40.23` (`llama3.1:8b`) | On-device private LLM inference (`ollama:11434`) |
| **Arize Phoenix** | `22.1.0` (`version-22.1.0-nonroot` image) | Open-source LLM tracing, spans & automated evals (`phoenix:6006`); Compose and Minikube use the same pinned image |
| **PostgreSQL / Redis / Kafka** | `18` / `8.8.1` / `Confluent 8.3.2` | Stateful data & messaging layer |
