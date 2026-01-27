.PHONY: all init plan apply destroy setup validate benchmark clean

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
	cd ansible && ansible-playbook playbooks/site.yml

setup-server:
	cd ansible && ansible-playbook playbooks/setup-server.yml

setup-clients:
	cd ansible && ansible-playbook playbooks/setup-clients.yml

validate:
	cd ansible && ansible-playbook playbooks/validate.yml

benchmark:
	cd ansible && ansible-playbook playbooks/benchmark.yml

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

# Help
help:
	@echo "Available targets:"
	@echo "  init         - Initialize Terraform"
	@echo "  plan         - Plan Terraform changes"
	@echo "  apply        - Apply Terraform configuration"
	@echo "  destroy      - Destroy all infrastructure"
	@echo "  setup        - Run full Ansible setup"
	@echo "  setup-server - Setup NFS server only"
	@echo "  setup-clients- Setup NFS clients only"
	@echo "  validate     - Run validation tests"
	@echo "  benchmark    - Run performance benchmarks"
	@echo "  ssh-server   - SSH to NFS server"
	@echo "  ssh-client   - SSH to first NFS client"
	@echo "  inventory    - Show Ansible inventory"
	@echo "  clean        - Clean up local files"
