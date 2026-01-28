#!/bin/bash
# Run NFS tests on EKS cluster with EFA support
# Usage: ./scripts/run-eks-tests.sh [NFS_SERVER_IP]

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
K8S_DIR="$PROJECT_DIR/k8s"
KUBECONFIG="${KUBECONFIG:-$PROJECT_DIR/kubeconfig}"

export KUBECONFIG

# Get NFS server IP from argument or terraform output
if [ -n "$1" ]; then
  NFS_SERVER_IP="$1"
else
  echo "Getting NFS server IP from Terraform..."
  NFS_SERVER_IP=$(cd "$PROJECT_DIR/terraform" && terraform output -raw nfs_server_private_ip 2>/dev/null || echo "")
  if [ -z "$NFS_SERVER_IP" ]; then
    echo "Error: Could not get NFS server IP. Please provide it as an argument."
    echo "Usage: $0 <NFS_SERVER_IP>"
    exit 1
  fi
fi

echo "========================================"
echo "NFS EKS Test Runner (EFA/RDMA)"
echo "========================================"
echo "NFS Server IP: $NFS_SERVER_IP"
echo "Kubeconfig: $KUBECONFIG"
echo ""

# Check if kubectl is configured
if ! kubectl cluster-info &>/dev/null; then
  echo "Error: kubectl not configured. Run:"
  echo "  export KUBECONFIG=$PROJECT_DIR/kubeconfig"
  echo "  # or"
  echo "  aws eks update-kubeconfig --name nfs-rdma-eks --region us-east-2"
  exit 1
fi

echo "Kubernetes cluster: $(kubectl config current-context)"
echo ""

# Check for EFA-enabled nodes
echo "=== Checking EKS Nodes ==="
kubectl get nodes -o wide
echo ""
EFA_NODES=$(kubectl get nodes -l node.kubernetes.io/efa=true -o name 2>/dev/null | wc -l)
if [ "$EFA_NODES" -eq 0 ]; then
  echo "WARNING: No EFA-enabled nodes found (label: node.kubernetes.io/efa=true)"
  echo "RDMA tests may not work correctly."
  echo ""
fi

# Create namespace
echo "=== Creating namespace ==="
kubectl apply -f "$K8S_DIR/namespace.yaml"

# Generate and apply ConfigMap with NFS server IP
echo "=== Creating ConfigMap ==="
cat > /tmp/nfs-configmap.yaml << EOF
apiVersion: v1
kind: ConfigMap
metadata:
  name: nfs-config
  namespace: nfs-test
data:
  NFS_SERVER: "${NFS_SERVER_IP}"
  NFS_EXPORT: "/nfs/data/exports"
  NFS_MOUNT_POINT: "/mnt/nfs"
  RDMA_PORT: "20049"
EOF
kubectl apply -f /tmp/nfs-configmap.yaml

# Function to wait for job completion
wait_for_job() {
  local JOB_NAME=$1
  local TIMEOUT=${2:-600}

  echo "Waiting for job $JOB_NAME to complete (timeout: ${TIMEOUT}s)..."
  if kubectl wait --for=condition=complete job/$JOB_NAME -n nfs-test --timeout=${TIMEOUT}s 2>/dev/null; then
    echo "Job $JOB_NAME completed successfully!"
    return 0
  else
    echo "Job $JOB_NAME did not complete in time or failed."
    return 1
  fi
}

# Menu
echo ""
echo "Select test to run:"
echo "  1) Run EFA RDMA test (NFSv4.1 TCP + RDMA comparison)"
echo "  2) Run comprehensive test job (all tests)"
echo "  3) Run individual TCP tests"
echo "  4) Cleanup all tests"
echo "  5) Show test status and logs"
echo "  6) Quick RDMA verification"
echo ""
read -p "Choice [1-6]: " CHOICE

case $CHOICE in
  1)
    echo ""
    echo "=== Running EFA RDMA Test ==="
    # Delete existing job if present
    kubectl delete job nfs-rdma-test -n nfs-test 2>/dev/null || true
    sleep 2
    kubectl apply -f "$K8S_DIR/test-nfs-rdma-ubuntu.yaml"

    # Follow logs
    echo "Waiting for pod to start..."
    sleep 5
    POD_NAME=$(kubectl get pods -n nfs-test -l job-name=nfs-rdma-test -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || echo "")

    if [ -n "$POD_NAME" ]; then
      echo "Following logs for $POD_NAME..."
      kubectl logs -f $POD_NAME -n nfs-test 2>/dev/null || {
        echo "Logs not available yet, waiting..."
        sleep 10
        kubectl logs $POD_NAME -n nfs-test
      }
    else
      wait_for_job nfs-rdma-test 600
      kubectl logs job/nfs-rdma-test -n nfs-test
    fi
    ;;

  2)
    echo ""
    echo "=== Running comprehensive test job ==="
    kubectl delete job nfs-comprehensive-test -n nfs-test 2>/dev/null || true
    kubectl apply -f "$K8S_DIR/test-all-job.yaml"

    wait_for_job nfs-comprehensive-test 600

    echo ""
    echo "=== Test Results ==="
    kubectl logs job/nfs-comprehensive-test -n nfs-test
    ;;

  3)
    echo ""
    echo "=== Running TCP test pods ==="
    kubectl delete pod nfs-v3-tcp-test nfs-v4-tcp-test -n nfs-test 2>/dev/null || true
    kubectl apply -f "$K8S_DIR/test-nfs-tcp.yaml"

    sleep 5
    echo "Waiting for pods..."
    kubectl wait --for=condition=Ready pod -l app=nfs-test -n nfs-test --timeout=120s || true

    sleep 30

    echo ""
    echo "=== TCP Test Results ==="
    for pod in $(kubectl get pods -n nfs-test -l test-type=tcp -o name 2>/dev/null); do
      echo ""
      echo "--- $pod ---"
      kubectl logs $pod -n nfs-test 2>/dev/null | tail -30
    done
    ;;

  4)
    echo ""
    echo "=== Cleaning up ==="
    kubectl delete pod -l app=nfs-test -n nfs-test 2>/dev/null || true
    kubectl delete job -l app=nfs-test -n nfs-test 2>/dev/null || true
    kubectl delete job nfs-comprehensive-test nfs-rdma-test -n nfs-test 2>/dev/null || true
    echo "Cleanup complete"
    ;;

  5)
    echo ""
    echo "=== Test Status ==="
    echo ""
    echo "Nodes:"
    kubectl get nodes -o wide
    echo ""
    echo "Pods:"
    kubectl get pods -n nfs-test -o wide
    echo ""
    echo "Jobs:"
    kubectl get jobs -n nfs-test
    echo ""

    # Show recent logs
    echo "=== Recent Logs ==="
    for job in nfs-rdma-test nfs-comprehensive-test; do
      if kubectl get job $job -n nfs-test &>/dev/null; then
        echo ""
        echo "--- $job ---"
        kubectl logs job/$job -n nfs-test 2>/dev/null | tail -50
      fi
    done
    ;;

  6)
    echo ""
    echo "=== Quick RDMA Verification ==="
    echo "Checking if RDMA is available on EKS nodes..."

    NODE=$(kubectl get nodes -l node.kubernetes.io/efa=true -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || echo "")
    if [ -z "$NODE" ]; then
      NODE=$(kubectl get nodes -o jsonpath='{.items[0].metadata.name}')
    fi

    echo "Running RDMA check on node: $NODE"
    kubectl run rdma-check --rm -it --restart=Never \
      --overrides="{\"spec\":{\"hostNetwork\":true,\"nodeName\":\"$NODE\",\"containers\":[{\"name\":\"check\",\"image\":\"ubuntu:22.04\",\"command\":[\"bash\",\"-c\",\"apt-get update && apt-get install -y rdma-core ibverbs-utils && echo '=== RDMA Devices ===' && rdma link show && echo '' && echo '=== IB Devices ===' && ibv_devices\"],\"securityContext\":{\"privileged\":true}}]}}" \
      --image=ubuntu:22.04 2>/dev/null || echo "Check completed"
    ;;

  *)
    echo "Invalid choice"
    exit 1
    ;;
esac

echo ""
echo "Done!"
