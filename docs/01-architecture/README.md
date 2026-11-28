# 🏗️ Pillar 01: System Architecture & Technical Design

> [!TIP]
> 🧭 **[Enterprise Platform Hub](../../README.md)** > **01. System Architecture & Technical Design**

---

## 🎯 Domain Overview

The **System Architecture & Technical Design** pillar defines the blueprint of the platform. It establishes GraphQL federation, bounded domain microservices, database-per-service isolation, asynchronous Kafka events, and zero-trust security with HashiCorp Vault and Keycloak. **Cloud scope:** AWS is the cloud target; Docker Compose and Minikube are local platforms. Cloud deployment is gated. See [Cloud Deployment Status](./CLOUD_DEPLOYMENT_STATUS.md).

```mermaid
flowchart TD
    subgraph Client ["Client Layer"]
        SPA["React 19 SPA (Nginx)"]
    end

    subgraph Gateway ["Edge & Routing Layer"]
        ROUTER["Cosmo Router 0.362.0<br/>(Apollo Federation v2)"]
    end

    subgraph Mesh ["Zero-Trust Service Mesh (Istio mTLS STRICT)"]
        PROD["products-service<br/>(Catalog Domain)"]
        ORD["orders-service<br/>(Saga Orchestrator)"]
        INV["inventory-service<br/>(Stock & Allocation)"]
        NOTIF["notification-service<br/>(SSE & Kafka Consumer)"]
        ML["demand-forecast-service<br/>(MLOps Inference API)"]
    end

    SPA -->|GraphQL & REST| ROUTER
    ROUTER --> PROD
    ROUTER --> ORD
    ROUTER --> INV
    ROUTER --> NOTIF
    ROUTER --> ML
```

---

## 📚 Document Index & Recommended Reading Order

| # | Document | Primary Persona | Strategic Scope & Key Takeaways |
| :-: | :--- | :--- | :--- |
| **1** | [**ARCHITECTURE.md**](./ARCHITECTURE.md) | Software Architects, Tech Leads | Master blueprint: Federated GraphQL schema, bounded contexts, Saga choreography, Spring Boot 4 / Java 21 reactor, and POS barcode engine. |
| **2** | [**API_DESIGN_AND_CONTRACTS.md**](./API_DESIGN_AND_CONTRACTS.md) | Backend Engineers, QA | OpenAPI 3.0 specs, RFC 7807 Problem Details error formats, RESTful standards, and Newman contract validation. |
| **3** | [**AWS_CLOUD_INFRASTRUCTURE.md**](./AWS_CLOUD_INFRASTRUCTURE.md) | Cloud Engineers, DevOps | AWS Terraform target roots and gated operations. |
| **4** | [**DISASTER_RECOVERY_STRATEGY.md**](./DISASTER_RECOVERY_STRATEGY.md) | SREs, Risk & Compliance | Business Impact Analysis (BIA), Warm Standby topology, RTO/RPO SLAs, and PostgreSQL / Kafka / MLflow recovery runbooks. |
| **5** | [**AWS_ARCHITECTURE_AUDIT.md**](./AWS_ARCHITECTURE_AUDIT.md) | Principal Architects, Auditors | Current AWS target boundary, gated deployment status, and checked-in evidence. |
| **6** | [**AWS_TERRAFORM_GOVERNANCE.md**](./AWS_TERRAFORM_GOVERNANCE.md) | Cloud Architects, Platform Engineers | AWS Terraform roots, environment/state governance, and gated apply controls. |
| **7** | [**IDENTITY_AND_SECRETS.md**](./IDENTITY_AND_SECRETS.md) | SecOps, Cloud Security Engineers | AWS OIDC/IRSA, local Kubernetes identity, and External Secrets Operator (ESO). |
| **8** | [**KUBERNETES_PLATFORM_SECURITY.md**](./KUBERNETES_PLATFORM_SECURITY.md) | Platform & Security Engineers | Istio `STRICT` mTLS, Pod Security Standards, non-root immutable rootfs hardening, NetworkPolicies, and OPA/Conftest/Gatekeeper enforcement. |
| **9** | [**ADR Catalog (Architecture Decision Records)**](./adr/README.md) | Entire Engineering Team | ADR-001 through ADR-010 documenting design decisions (Federation, Event Sourcing, IAM, Vault, KEDA, LGTM). |

---

## 🧭 Platform Documentation Pillars

* 🏗️ **Pillar 01:** System Architecture (You are here)
* 🚀 **[Pillar 02: Operations & Local Deployment](../02-operations/README.md)**
* 🛡️ **[Pillar 03: DevSecOps, Governance & Testing](../03-devsecops-and-testing/README.md)**
* 📊 **[Pillar 04: Observability & Telemetry](../04-observability/README.md)**
# Cloud provider and deployment status

This project is AWS-targeted. Cloud execution is gated; consult [Cloud Deployment Status](./CLOUD_DEPLOYMENT_STATUS.md) before using any cloud runbook. This guide describes AWS as the cloud target; no live AWS deployment is asserted.
