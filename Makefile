.PHONY: all init plan apply destroy setup validate benchmark clean \
        eks-apply eks-destroy eks-kubeconfig eks-test eks-logs eks-status \
        eks-nodes-setup eks-rdma-test

# Default target
all: apply setup validate

# Terraform commands
init:
	cd terraform && terraform init

plan: init
	cd terraform && terraform plan

apply: init
	cd terraform && terraform apply -auto-approve

destroy:
	cd terraform && terraform destroy -auto-approve

# Ansible commands
setup:
	cd ansible && ansible-playbook -i inventory/hosts.yml playbooks/site.yml

setup-server:
	cd ansible && ansible-playbook -i inventory/hosts.yml playbooks/setup-server.yml

setup-clients:
	cd ansible && ansible-playbook -i inventory/hosts.yml playbooks/setup-clients.yml

validate:
	cd ansible && ansible-playbook -i inventory/hosts.yml playbooks/validate.yml

benchmark:
	cd ansible && ansible-playbook -i inventory/hosts.yml playbooks/benchmark.yml

# Utility commands
ssh-server:
	@cd terraform && terraform output -raw ssh_command_server | bash

ssh-client:
	@cd terraform && $$(terraform output -json ssh_command_clients | jq -r '.[0]')

inventory:
	@cat ansible/inventory/hosts.yml

clean:
	rm -rf terraform/.terraform
	rm -rf terraform/.terraform.lock.hcl
	rm -rf terraform/terraform.tfstate*
	rm -f *.pem
	rm -f ansible/inventory/hosts.yml
	rm -f kubeconfig

# =============================================================================
# EKS Commands - Deploy EKS cluster with EFA support for NFS RDMA testing
# =============================================================================

# Deploy everything including EKS with EFA
eks-deploy: init
	@echo "Deploying infrastructure with EKS (EFA-enabled nodes in placement group)..."
	cd terraform && terraform apply -var="create_eks=true" -auto-approve
	@echo ""
	@echo "Waiting for EKS nodes to be ready..."
	@sleep 30
	@$(MAKE) eks-wait-nodes
	@echo ""
	@echo "EKS deployment complete! Run 'make eks-test' to test NFS RDMA."

# Just add EKS to existing infrastructure
eks-apply: init
	cd terraform && terraform apply -var="create_eks=true" -auto-approve

eks-destroy:
	cd terraform && terraform destroy -var="create_eks=true" -target=aws_instance.eks_node -auto-approve || true
	cd terraform && terraform destroy -var="create_eks=true" -auto-approve

eks-kubeconfig:
	@echo "Kubeconfig: $(PWD)/kubeconfig"
	@echo ""
	@echo "To use:"
	@echo "  export KUBECONFIG=$(PWD)/kubeconfig"
	@echo ""
	@cd terraform && terraform output -raw eks_kubeconfig_command 2>/dev/null || echo "EKS not deployed"

eks-wait-nodes:
	@echo "Waiting for EKS nodes to join cluster..."
	@KUBECONFIG=$(PWD)/kubeconfig kubectl wait --for=condition=Ready nodes --all --timeout=300s 2>/dev/null || \
		(echo "Nodes not ready yet, checking status..."; KUBECONFIG=$(PWD)/kubeconfig kubectl get nodes)

eks-test:
	@KUBECONFIG=$(PWD)/kubeconfig ./scripts/run-eks-tests.sh

eks-rdma-test:
	@echo "Running EFA RDMA test on EKS..."
	@KUBECONFIG=$(PWD)/kubeconfig kubectl delete job nfs-rdma-test -n nfs-test 2>/dev/null || true
	@KUBECONFIG=$(PWD)/kubeconfig kubectl apply -f k8s/namespace.yaml
	@NFS_IP=$$(cd terraform && terraform output -raw nfs_server_private_ip); \
	 cat k8s/configmap.yaml.tpl | sed "s/NFS_SERVER_IP/$$NFS_IP/g" | KUBECONFIG=$(PWD)/kubeconfig kubectl apply -f - || \
	 (echo "Creating configmap..."; \
	  echo "apiVersion: v1\nkind: ConfigMap\nmetadata:\n  name: nfs-config\n  namespace: nfs-test\ndata:\n  NFS_SERVER: \"$$NFS_IP\"\n  NFS_EXPORT: \"/nfs/data/exports\"\n  RDMA_PORT: \"20049\"" | KUBECONFIG=$(PWD)/kubeconfig kubectl apply -f -)
	@KUBECONFIG=$(PWD)/kubeconfig kubectl apply -f k8s/test-nfs-rdma-ubuntu.yaml
	@echo "Waiting for test to start..."
	@sleep 10
	@KUBECONFIG=$(PWD)/kubeconfig kubectl logs -f job/nfs-rdma-test -n nfs-test 2>/dev/null || \
		(sleep 20 && KUBECONFIG=$(PWD)/kubeconfig kubectl logs job/nfs-rdma-test -n nfs-test)

eks-logs:
	@KUBECONFIG=$(PWD)/kubeconfig kubectl logs -n nfs-test -l app=nfs-test --tail=100 2>/dev/null || \
		KUBECONFIG=$(PWD)/kubeconfig kubectl logs job/nfs-rdma-test -n nfs-test --tail=100

eks-status:
	@echo "=== EKS Cluster ==="
	@KUBECONFIG=$(PWD)/kubeconfig kubectl cluster-info 2>/dev/null || echo "Not connected"
	@echo ""
	@echo "=== Nodes ==="
	@KUBECONFIG=$(PWD)/kubeconfig kubectl get nodes -o wide 2>/dev/null || echo "No nodes"
	@echo ""
	@echo "=== Node Labels ==="
	@KUBECONFIG=$(PWD)/kubeconfig kubectl get nodes --show-labels 2>/dev/null | grep -E "NAME|efa" || true
	@echo ""
	@echo "=== NFS Test Resources ==="
	@KUBECONFIG=$(PWD)/kubeconfig kubectl get all -n nfs-test 2>/dev/null || echo "No test namespace"

eks-ssh:
	@echo "SSH to EKS nodes:"
	@cd terraform && terraform output -json eks_node_ssh_commands 2>/dev/null | jq -r '.[]' || echo "EKS not deployed"

eks-verify-efa:
	@echo "Verifying EFA on EKS nodes..."
	@NODE=$$(KUBECONFIG=$(PWD)/kubeconfig kubectl get nodes -o jsonpath='{.items[0].metadata.name}' 2>/dev/null); \
	 if [ -n "$$NODE" ]; then \
	   echo "Checking node: $$NODE"; \
	   KUBECONFIG=$(PWD)/kubeconfig kubectl run efa-check --rm -it --restart=Never \
	     --overrides='{"spec":{"hostNetwork":true,"nodeName":"'$$NODE'","containers":[{"name":"check","image":"ubuntu:22.04","command":["bash","-c","apt-get update >/dev/null && apt-get install -y rdma-core ibverbs-utils >/dev/null 2>&1; echo \"=== RDMA Devices ===\"; rdma link show; echo \"\"; echo \"=== IB Devices ===\"; ibv_devices 2>/dev/null || echo \"No IB devices\""],"securityContext":{"privileged":true}}]}}' \
	     --image=ubuntu:22.04; \
	 else \
	   echo "No EKS nodes found"; \
	 fi

# Help
help:
	@echo "Available targets:"
	@echo ""
	@echo "Infrastructure (NFS Server + EC2 Clients):"
	@echo "  init          - Initialize Terraform"
	@echo "  plan          - Plan Terraform changes"
	@echo "  apply         - Apply Terraform configuration"
	@echo "  destroy       - Destroy all infrastructure"
	@echo ""
	@echo "Ansible (EC2 Configuration):"
	@echo "  setup         - Run full Ansible setup"
	@echo "  setup-server  - Setup NFS server only"
	@echo "  setup-clients - Setup NFS clients only"
	@echo "  validate      - Run validation tests"
	@echo "  benchmark     - Run performance benchmarks"
	@echo ""
	@echo "EKS (Kubernetes Testing with EFA):"
	@echo "  eks-deploy    - Deploy EKS cluster with EFA (full setup)"
	@echo "  eks-apply     - Add EKS to existing infrastructure"
	@echo "  eks-destroy   - Destroy EKS cluster"
	@echo "  eks-kubeconfig- Show kubeconfig info"
	@echo "  eks-test      - Run interactive NFS test menu"
	@echo "  eks-rdma-test - Run EFA RDMA test directly"
	@echo "  eks-logs      - Show EKS test pod logs"
	@echo "  eks-status    - Show EKS cluster status"
	@echo "  eks-ssh       - Show SSH commands for EKS nodes"
	@echo "  eks-verify-efa- Verify EFA is working on nodes"
	@echo ""
	@echo "Utilities:"
	@echo "  ssh-server    - SSH to NFS server"
	@echo "  ssh-client    - SSH to first NFS client"
	@echo "  inventory     - Show Ansible inventory"
	@echo "  clean         - Clean up local files"
