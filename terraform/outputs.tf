output "nfs_server_public_ip" {
  description = "Public IP of the NFS server"
  value       = aws_eip.nfs_server.public_ip
}

output "nfs_server_private_ip" {
  description = "Private IP of the NFS server"
  value       = aws_network_interface.nfs_server_efa.private_ip
}

output "nfs_server_instance_id" {
  description = "Instance ID of the NFS server"
  value       = aws_instance.nfs_server.id
}

output "nfs_client_public_ips" {
  description = "Public IPs of the NFS clients"
  value       = aws_eip.nfs_client[*].public_ip
}

output "nfs_client_private_ips" {
  description = "Private IPs of the NFS clients"
  value       = aws_network_interface.nfs_client_efa[*].private_ip
}

output "nfs_client_instance_ids" {
  description = "Instance IDs of the NFS clients"
  value       = aws_instance.nfs_client[*].id
}

output "placement_group_name" {
  description = "Name of the EFA placement group"
  value       = aws_placement_group.efa.name
}

output "security_group_id" {
  description = "Security group ID"
  value       = aws_security_group.nfs_efa.id
}

output "ssh_key_file" {
  description = "Path to the SSH private key"
  value       = local_file.private_key.filename
}

output "ssh_command_server" {
  description = "SSH command to connect to NFS server"
  value       = "ssh -i ${local_file.private_key.filename} ubuntu@${aws_eip.nfs_server.public_ip}"
}

output "ssh_command_clients" {
  description = "SSH commands to connect to NFS clients"
  value       = [for ip in aws_eip.nfs_client[*].public_ip : "ssh -i ${local_file.private_key.filename} ubuntu@${ip}"]
}

output "subnet_cidr" {
  description = "CIDR block of the subnet used"
  value       = data.aws_subnet.selected.cidr_block
}

output "ansible_inventory" {
  description = "Ansible inventory content"
  value = templatefile("${path.module}/templates/inventory.tpl", {
    server_public_ip  = aws_eip.nfs_server.public_ip
    server_private_ip = aws_network_interface.nfs_server_efa.private_ip
    client_public_ips = aws_eip.nfs_client[*].public_ip
    client_private_ips = aws_network_interface.nfs_client_efa[*].private_ip
    ssh_key_file      = abspath(local_file.private_key.filename)
    subnet_cidr       = data.aws_subnet.selected.cidr_block
  })
}

# Generate Ansible inventory file
resource "local_file" "ansible_inventory" {
  content = templatefile("${path.module}/templates/inventory.tpl", {
    server_public_ip  = aws_eip.nfs_server.public_ip
    server_private_ip = aws_network_interface.nfs_server_efa.private_ip
    client_public_ips = aws_eip.nfs_client[*].public_ip
    client_private_ips = aws_network_interface.nfs_client_efa[*].private_ip
    ssh_key_file      = abspath(local_file.private_key.filename)
    subnet_cidr       = data.aws_subnet.selected.cidr_block
  })
  filename = "${path.module}/../ansible/inventory/hosts.yml"
}

# EKS Outputs
output "eks_cluster_name" {
  description = "Name of the EKS cluster"
  value       = var.create_eks ? aws_eks_cluster.this[0].name : null
}

output "eks_cluster_endpoint" {
  description = "EKS cluster endpoint"
  value       = var.create_eks ? aws_eks_cluster.this[0].endpoint : null
}

output "eks_kubeconfig_command" {
  description = "Command to update kubeconfig"
  value       = var.create_eks ? "aws --profile ${var.aws_profile} --region ${var.aws_region} eks update-kubeconfig --name ${aws_eks_cluster.this[0].name}" : null
}

output "eks_kubeconfig_file" {
  description = "Path to generated kubeconfig file"
  value       = var.create_eks ? local_file.kubeconfig[0].filename : null
}

output "eks_node_instance_ids" {
  description = "Instance IDs of EKS nodes"
  value       = var.create_eks ? aws_instance.eks_node[*].id : []
}

output "eks_node_ssh_commands" {
  description = "SSH commands to connect to EKS nodes"
  value       = var.create_eks ? [for i, ip in aws_instance.eks_node[*].public_ip : "ssh -i ${local_file.private_key.filename} ubuntu@${ip}" if ip != null] : []
}
