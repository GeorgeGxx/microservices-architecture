#!/usr/bin/env bash
# ==============================================================================
# 🚀 Velero v1.18.3 Automated Production Cluster Deployment
# ==============================================================================
# Deploys the AWS-backed Velero chart. Minikube has no local object-storage
# backend in this repository, so it must not be reported as a supported target.
# Usage:
#   VELERO_BUCKET=<existing-s3-bucket> ./scripts/deploy-velero.sh [--region <aws-region>]
# ==============================================================================
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

VELERO_NAMESPACE="velero"
CHART_VERSION="8.7.0" # Compatible with Velero 1.18.x
VELERO_BUCKET="${VELERO_BUCKET:-}"
AWS_REGION="${AWS_DEFAULT_REGION:-us-east-1}"
VELERO_PREFIX="${VELERO_PREFIX:-cluster-backups}"

while (($#)); do
  case "$1" in
    --bucket)
      [[ $# -ge 2 ]] || { echo "Missing value for --bucket" >&2; exit 2; }
      VELERO_BUCKET="$2"
      shift 2
      ;;
    --region)
      [[ $# -ge 2 ]] || { echo "Missing value for --region" >&2; exit 2; }
      AWS_REGION="$2"
      shift 2
      ;;
    --prefix)
      [[ $# -ge 2 ]] || { echo "Missing value for --prefix" >&2; exit 2; }
      VELERO_PREFIX="$2"
      shift 2
      ;;
    --help|-h)
      sed -n '3,9p' "$0"
      exit 0
      ;;
    *) echo "Unknown argument: $1" >&2; exit 2 ;;
  esac
done

if [[ -z "$VELERO_BUCKET" ]]; then
  echo "An existing S3 bucket is required. Set VELERO_BUCKET or pass --bucket." >&2
  exit 2
fi
if [[ ! "$VELERO_BUCKET" =~ ^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$ ]]; then
  echo "Invalid S3 bucket name: ${VELERO_BUCKET}" >&2
  exit 2
fi
case "$VELERO_BUCKET" in
  *..*|*.-*|*-.*)
    echo "Invalid S3 bucket name: adjacent periods and period-hyphen combinations are not allowed." >&2
    exit 2
    ;;
esac

log() {
  echo -e "\033[1;34m[$(date -u +'%Y-%m-%dT%H:%M:%SZ')] [INFO]\033[0m $*"
}
log_success() {
  echo -e "\033[1;32m[$(date -u +'%Y-%m-%dT%H:%M:%SZ')] [SUCCESS]\033[0m $*"
}
log_warn() {
  echo -e "\033[1;33m[$(date -u +'%Y-%m-%dT%H:%M:%SZ')] [WARN]\033[0m $*"
}
log_error() {
  echo -e "\033[1;31m[$(date -u +'%Y-%m-%dT%H:%M:%SZ')] [ERROR]\033[0m $*" >&2
}

# 1. Validate Prerequisites
for cmd in kubectl helm; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    log_error "Required command not found: ${cmd}"
    exit 1
  fi
done

if ! command -v velero >/dev/null 2>&1; then
  log_warn "Velero CLI not found. Automatically installing v1.18.3..."
  "${SCRIPT_DIR}/install-velero.sh" v1.18.3
fi

log "Verifying connectivity to Kubernetes cluster..."
kubectl cluster-info >/dev/null

# 2. Configure Velero Helm Repository
log "Updating VMware Tanzu Helm repository..."
helm repo add vmware-tanzu https://vmware-tanzu.github.io/helm-charts >/dev/null 2>&1 || true
helm repo update vmware-tanzu >/dev/null

# 3. Prepare Namespace
log "Ensuring namespace '${VELERO_NAMESPACE}'..."
kubectl create namespace "${VELERO_NAMESPACE}" --dry-run=client -o yaml | kubectl apply -f -

# 4. Deploy / Upgrade Velero v1.18.3
VALUES_FILE="${ROOT_DIR}/deploy/kubernetes/common/bcdr/velero-values.yaml"
SCHEDULE_FILE="${ROOT_DIR}/deploy/kubernetes/common/bcdr/velero-schedule.yaml"
[[ -f "$VALUES_FILE" ]] || { log_error "Values file not found: ${VALUES_FILE}"; exit 1; }

log "Deploying Velero Server v1.18.3 (Chart version ~${CHART_VERSION})..."
helm upgrade --install velero vmware-tanzu/velero \
  --namespace "${VELERO_NAMESPACE}" \
  --version "${CHART_VERSION}" \
  -f "${VALUES_FILE}" \
  --set-string "configuration.backupStorageLocation[0].bucket=${VELERO_BUCKET}" \
  --set-string "configuration.backupStorageLocation[0].prefix=${VELERO_PREFIX}" \
  --set-string "configuration.backupStorageLocation[0].config.region=${AWS_REGION}" \
  --set-string "configuration.volumeSnapshotLocation[0].config.region=${AWS_REGION}" \
  --wait \
  --timeout 7m

log "Waiting for Velero deployment to become ready..."
kubectl rollout status deployment/velero -n "${VELERO_NAMESPACE}" --timeout=120s

log "Waiting for Node-Agent (Kopia) DaemonSet to become ready across all nodes..."
kubectl rollout status daemonset/node-agent -n "${VELERO_NAMESPACE}" --timeout=180s

# 5. Apply BCDR Backup Schedule
if [[ -f "$SCHEDULE_FILE" ]]; then
  log "Applying recurring Backup Schedule (${SCHEDULE_FILE})..."
  kubectl apply -f "${SCHEDULE_FILE}"
fi

log_success "Velero v1.18.3 has been successfully deployed to the cluster."
echo ""
velero version || true
echo ""
log "Active schedules:"
velero schedule get || true
