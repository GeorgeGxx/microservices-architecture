# ==============================================================================
# Namespaces
# ==============================================================================
resource "kubernetes_namespace" "namespaces" {
  for_each = toset([
    "gatekeeper-system",
    "argocd",
    "observability",
    "opencost",
    "auth",
    "data",
    "vault",
    "keda",
    "dev"
  ])

  metadata {
    name = each.key
    labels = each.key == "dev" ? {
      "istio-injection"                            = "enabled"
      "environment"                                = "dev"
      "pod-security.kubernetes.io/enforce"         = "privileged"
      "pod-security.kubernetes.io/enforce-version" = "latest"
      "pod-security.kubernetes.io/warn"            = "restricted"
      "pod-security.kubernetes.io/warn-version"    = "latest"
      "pod-security.kubernetes.io/audit"           = "restricted"
      "pod-security.kubernetes.io/audit-version"   = "latest"
      } : {
      "environment" = each.key
    }
  }
}

# ==============================================================================
# 2. Gatekeeper (OPA Admission Controller)
# ==============================================================================
resource "helm_release" "gatekeeper" {
  depends_on = [kubernetes_namespace.namespaces]

  name       = "gatekeeper"
  repository = "https://open-policy-agent.github.io/gatekeeper/charts"
  chart      = "gatekeeper"
  version    = "3.23.0"
  namespace  = "gatekeeper-system"
  timeout    = 600

  set = [
    {
      name  = "controllerManager.resources.requests.cpu"
      value = "100m"
    },
    {
      name  = "controllerManager.resources.requests.memory"
      value = "256Mi"
    },
    {
      name  = "controllerManager.resources.limits.cpu"
      value = "500m"
    },
    {
      name  = "controllerManager.resources.limits.memory"
      value = "512Mi"
    },
    {
      name  = "audit.resources.requests.cpu"
      value = "100m"
    },
    {
      name  = "audit.resources.requests.memory"
      value = "128Mi"
    }
  ]
}

# ==============================================================================
# 3. ArgoCD (GitOps Engine — v3.6.6 / Helm Chart 10.20.12)
# ==============================================================================
resource "helm_release" "argocd" {
  depends_on = [kubernetes_namespace.namespaces]

  name       = "argocd"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argo-cd"
  version    = "10.20.12"
  namespace  = "argocd"
  timeout    = 600

  values = [
    file("${path.module}/../../../deploy/helm/values/argocd-minikube.yaml")
  ]

  set_sensitive = [
    {
      name  = "configs.secret.argocdServerAdminPassword"
      value = var.argocd_admin_password_hash
    }
  ]

  set = [
    {
      name  = "configs.secret.argocdServerAdminPasswordMtime"
      value = var.argocd_admin_password_mtime
    },
    {
      name  = "server.service.type"
      value = "NodePort"
    },
    {
      name  = "server.service.nodePortHttp"
      value = "30088"
    },
    {
      name  = "server.insecure"
      value = "false"
    },
    {
      name  = "configs.params.server\\.insecure"
      value = "false"
    },
    {
      name  = "server.resources.requests.cpu"
      value = "100m"
    },
    {
      name  = "server.resources.requests.memory"
      value = "128Mi"
    },
    {
      name  = "server.resources.limits.cpu"
      value = "500m"
    },
    {
      name  = "server.resources.limits.memory"
      value = "512Mi"
    },
    {
      name  = "repoServer.resources.requests.cpu"
      value = "100m"
    },
    {
      name  = "repoServer.resources.requests.memory"
      value = "128Mi"
    },
    {
      name  = "repoServer.resources.limits.cpu"
      value = "500m"
    },
    {
      name  = "repoServer.resources.limits.memory"
      value = "512Mi"
    },
    {
      name  = "controller.resources.requests.cpu"
      value = "100m"
    },
    {
      name  = "controller.resources.requests.memory"
      value = "256Mi"
    },
    {
      name  = "controller.resources.limits.cpu"
      value = "500m"
    },
    {
      name  = "controller.resources.limits.memory"
      value = "1024Mi"
    },
    # Fast reconciliation (poll Git every 15s without jitter for rapid dev sync)
    {
      name  = "configs.cm.timeout\\.reconciliation"
      value = "15s"
    },
    {
      name  = "configs.cm.timeout\\.reconciliation\\.jitter"
      value = "0s"
    },
    {
      name  = "configs.params.reposerver\\.default\\.cache\\.expiration"
      value = "15s"
    },
    {
      name  = "configs.params.controller\\.app\\.state\\.cache\\.expiration"
      value = "15s"
    }
  ]
}

# ==============================================================================
# 4. Observability: Prometheus & Grafana (kube-prometheus-stack)
# ==============================================================================
resource "helm_release" "observability" {
  depends_on = [kubernetes_namespace.namespaces]

  name       = "kube-prometheus"
  repository = "https://prometheus-community.github.io/helm-charts"
  chart      = "kube-prometheus-stack"
  version    = "89.2.2"
  namespace  = "observability"
  timeout    = 900

  set = [
    {
      name  = "grafana.adminPassword"
      value = var.grafana_admin_password
    },
    {
      name  = "grafana.image.tag"
      value = "13.2.3"
    },
    {
      name  = "grafana.service.type"
      value = "NodePort"
    },
    {
      name  = "grafana.service.nodePort"
      value = "30030"
    },
    {
      name  = "grafana.sidecar.datasources.defaultDatasourceEnabled"
      value = "false"
    },
    {
      name  = "grafana.env.GF_PLUGINS_PREINSTALL_AUTO_UPDATE"
      value = "false"
    },
    {
      name  = "grafana.env.GF_PLUGINS_PREINSTALL_DISABLED"
      value = "true"
    },
    # Persistent Prometheus history for restart-safe technical dashboards.
    {
      name  = "prometheus.prometheusSpec.retention"
      value = "7d"
    },
    {
      name  = "prometheus.prometheusSpec.retentionSize"
      value = "8GB"
    },
    {
      name  = "prometheus.prometheusSpec.storageSpec.volumeClaimTemplate.spec.resources.requests.storage"
      value = "10Gi"
    },
    {
      name  = "prometheus.prometheusSpec.resources.requests.cpu"
      value = "250m"
    },
    {
      name  = "prometheus.prometheusSpec.resources.requests.memory"
      value = "512Mi"
    },
    {
      name  = "prometheus.prometheusSpec.resources.limits.cpu"
      value = "1000m"
    },
    {
      name  = "prometheus.prometheusSpec.resources.limits.memory"
      value = "1536Mi"
    },
    # Disable non-exposed host components in Minikube to keep all Prometheus targets green
    {
      name  = "kubeControllerManager.enabled"
      value = "false"
    },
    {
      name  = "kubeScheduler.enabled"
      value = "false"
    },
    {
      name  = "kubeEtcd.enabled"
      value = "false"
    },
    {
      name  = "kubeProxy.enabled"
      value = "false"
    },
    # Enable discovery of ServiceMonitors across all namespaces (including staging)
    {
      name  = "prometheus.prometheusSpec.serviceMonitorSelectorNilUsesHelmValues"
      value = "false"
    },
    {
      name  = "prometheus.prometheusSpec.podMonitorSelectorNilUsesHelmValues"
      value = "false"
    }
  ]
}

# ==============================================================================
# 5. KEDA (Kubernetes Event-driven Autoscaling) v2.21.2
# ==============================================================================
resource "helm_release" "keda" {
  depends_on = [kubernetes_namespace.namespaces]

  name       = "keda"
  repository = "https://kedacore.github.io/charts"
  chart      = "keda"
  version    = "2.21.2"
  namespace  = "keda"
  timeout    = 600

  set = [
    {
      name  = "operator.resources.requests.cpu"
      value = "100m"
    },
    {
      name  = "operator.resources.requests.memory"
      value = "128Mi"
    },
    {
      name  = "operator.resources.limits.cpu"
      value = "500m"
    },
    {
      name  = "operator.resources.limits.memory"
      value = "384Mi"
    },
    {
      name  = "metricsServer.resources.requests.cpu"
      value = "100m"
    },
    {
      name  = "metricsServer.resources.requests.memory"
      value = "128Mi"
    },
    {
      name  = "metricsServer.resources.limits.cpu"
      value = "500m"
    },
    {
      name  = "metricsServer.resources.limits.memory"
      value = "384Mi"
    }
  ]
}
