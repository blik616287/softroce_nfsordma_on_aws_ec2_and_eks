# EKS Cluster for NFS testing with EFA support
# Creates EKS cluster with nodes in the same placement group as NFS server

locals {
  eks_cluster_name = "${var.project}-eks"
}

# IAM Role for EKS Cluster
resource "aws_iam_role" "eks_cluster" {
  count = var.create_eks ? 1 : 0
  name  = "${local.eks_cluster_name}-cluster-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action = "sts:AssumeRole"
      Effect = "Allow"
      Principal = {
        Service = "eks.amazonaws.com"
      }
    }]
  })

  tags = local.common_tags
}

resource "aws_iam_role_policy_attachment" "eks_cluster_policy" {
  count      = var.create_eks ? 1 : 0
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSClusterPolicy"
  role       = aws_iam_role.eks_cluster[0].name
}

resource "aws_iam_role_policy_attachment" "eks_vpc_resource_controller" {
  count      = var.create_eks ? 1 : 0
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSVPCResourceController"
  role       = aws_iam_role.eks_cluster[0].name
}

# IAM Role for EKS Node Group
resource "aws_iam_role" "eks_node" {
  count = var.create_eks ? 1 : 0
  name  = "${local.eks_cluster_name}-node-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action = "sts:AssumeRole"
      Effect = "Allow"
      Principal = {
        Service = "ec2.amazonaws.com"
      }
    }]
  })

  tags = local.common_tags
}

resource "aws_iam_role_policy_attachment" "eks_worker_node_policy" {
  count      = var.create_eks ? 1 : 0
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSWorkerNodePolicy"
  role       = aws_iam_role.eks_node[0].name
}

resource "aws_iam_role_policy_attachment" "eks_cni_policy" {
  count      = var.create_eks ? 1 : 0
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKS_CNI_Policy"
  role       = aws_iam_role.eks_node[0].name
}

resource "aws_iam_role_policy_attachment" "eks_container_registry" {
  count      = var.create_eks ? 1 : 0
  policy_arn = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly"
  role       = aws_iam_role.eks_node[0].name
}

# IAM Instance Profile for self-managed nodes
resource "aws_iam_instance_profile" "eks_node" {
  count = var.create_eks ? 1 : 0
  name  = "${local.eks_cluster_name}-node-profile"
  role  = aws_iam_role.eks_node[0].name
}

# Security Group for EKS Cluster
resource "aws_security_group" "eks_cluster" {
  count       = var.create_eks ? 1 : 0
  name        = "${local.eks_cluster_name}-cluster-sg"
  description = "Security group for EKS cluster"
  vpc_id      = data.aws_vpc.selected.id

  ingress {
    description = "Allow traffic from EKS nodes"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    security_groups = [aws_security_group.nfs_efa.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(local.common_tags, {
    Name = "${local.eks_cluster_name}-cluster-sg"
  })
}

# Allow EKS control plane to communicate with worker nodes (kubelet, etc.)
resource "aws_security_group_rule" "eks_cluster_to_nodes" {
  count                    = var.create_eks ? 1 : 0
  type                     = "ingress"
  from_port                = 443
  to_port                  = 443
  protocol                 = "tcp"
  security_group_id        = aws_security_group.nfs_efa.id
  source_security_group_id = aws_security_group.eks_cluster[0].id
  description              = "EKS control plane to worker nodes (API server)"
}

resource "aws_security_group_rule" "eks_cluster_to_nodes_kubelet" {
  count                    = var.create_eks ? 1 : 0
  type                     = "ingress"
  from_port                = 10250
  to_port                  = 10250
  protocol                 = "tcp"
  security_group_id        = aws_security_group.nfs_efa.id
  source_security_group_id = aws_security_group.eks_cluster[0].id
  description              = "EKS control plane to kubelet"
}

# Get additional subnets for EKS (needs at least 2 AZs)
data "aws_subnets" "eks" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.selected.id]
  }
}

# EKS Cluster
resource "aws_eks_cluster" "this" {
  count    = var.create_eks ? 1 : 0
  name     = local.eks_cluster_name
  role_arn = aws_iam_role.eks_cluster[0].arn
  version  = var.eks_version

  vpc_config {
    subnet_ids              = slice(data.aws_subnets.eks.ids, 0, min(2, length(data.aws_subnets.eks.ids)))
    security_group_ids      = [aws_security_group.eks_cluster[0].id]
    endpoint_private_access = true
    endpoint_public_access  = true
  }

  depends_on = [
    aws_iam_role_policy_attachment.eks_cluster_policy,
    aws_iam_role_policy_attachment.eks_vpc_resource_controller,
  ]

  tags = merge(local.common_tags, {
    Name = local.eks_cluster_name
  })
}

# Data source for Ubuntu EKS AMI
data "aws_ami" "eks_ubuntu" {
  count       = var.create_eks ? 1 : 0
  most_recent = true
  owners      = ["099720109477"] # Canonical

  filter {
    name   = "name"
    values = ["ubuntu-eks/k8s_${var.eks_version}/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# EFA Network Interfaces for EKS Nodes
resource "aws_network_interface" "eks_node_efa" {
  count           = var.create_eks ? var.eks_node_count : 0
  subnet_id       = data.aws_subnet.selected.id
  security_groups = [aws_security_group.nfs_efa.id]
  interface_type  = "efa"

  tags = merge(local.common_tags, {
    Name = "${local.eks_cluster_name}-node-${count.index + 1}-efa"
  })
}

# Self-managed EKS Nodes with EFA (in same placement group as NFS server)
resource "aws_instance" "eks_node" {
  count = var.create_eks ? var.eks_node_count : 0

  ami                  = data.aws_ami.eks_ubuntu[0].id
  instance_type        = var.eks_node_instance_type
  key_name             = aws_key_pair.this.key_name
  iam_instance_profile = aws_iam_instance_profile.eks_node[0].name

  # Same placement group as NFS server for EFA/RDMA
  placement_group = aws_placement_group.efa.id

  network_interface {
    network_interface_id = aws_network_interface.eks_node_efa[count.index].id
    device_index         = 0
  }

  root_block_device {
    volume_size = 100
    volume_type = "gp3"
    encrypted   = true

    tags = merge(local.common_tags, {
      Name = "${local.eks_cluster_name}-node-${count.index + 1}-root"
    })
  }

  user_data = base64encode(<<-EOF
#!/bin/bash
set -ex

# Log all output
exec > >(tee /var/log/user-data.log) 2>&1
echo "Starting EKS node setup at $(date)"

# Install EFA
echo "Installing EFA..."
apt-get update
DEBIAN_FRONTEND=noninteractive apt-get install -y curl tar gzip

cd /tmp
curl -O https://efa-installer.amazonaws.com/aws-efa-installer-latest.tar.gz
tar -xf aws-efa-installer-latest.tar.gz
cd aws-efa-installer
# Run EFA installer - ignore exit code as pingpong test fails on single node
./efa_installer.sh -y || echo "EFA installer completed with warnings (expected)"

# Install linux-modules-extra for rpcrdma support
DEBIAN_FRONTEND=noninteractive apt-get install -y linux-modules-extra-$(uname -r) nfs-common

# Load EFA and RDMA modules
modprobe efa || true
modprobe ib_core || true
modprobe ib_uverbs || true
modprobe rdma_cm || true
modprobe rdma_ucm || true
modprobe rdma_rxe || true
modprobe rpcrdma || true

# Create SoftROCE device (required for NFS RDMA - EFA alone doesn't work)
IFACE=$(ip route | grep default | awk '{print $5}' | head -1)
rdma link add rxe0 type rxe netdev $IFACE 2>/dev/null || true

# Persist modules
cat > /etc/modules-load.d/efa-rdma.conf << 'MODEOF'
efa
ib_core
ib_uverbs
rdma_cm
rdma_ucm
rdma_rxe
rpcrdma
MODEOF

# Create systemd service for SoftROCE persistence
cat > /etc/systemd/system/softroce.service << 'SVCEOF'
[Unit]
Description=Create SoftROCE (RXE) device for NFS RDMA
After=network.target

[Service]
Type=oneshot
ExecStart=/bin/bash -c 'IFACE=$(ip route | grep default | awk "{print $5}" | head -1); rdma link show rxe0 2>/dev/null || rdma link add rxe0 type rxe netdev $IFACE'
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
SVCEOF

systemctl daemon-reload
systemctl enable softroce.service

# Verify EFA
echo "Verifying EFA installation..."
/opt/amazon/efa/bin/fi_info -p efa || echo "EFA verification will complete after reboot"

# Show RDMA devices
rdma link show || echo "RDMA devices will be available after full boot"
ibv_devices || echo "IB devices will be available after full boot"

# Install NFS client packages
DEBIAN_FRONTEND=noninteractive apt-get install -y nfs-common

# Bootstrap to EKS cluster
echo "Bootstrapping to EKS cluster..."
/etc/eks/bootstrap.sh ${local.eks_cluster_name} \
  --kubelet-extra-args '--node-labels=node.kubernetes.io/efa=true'

echo "EKS node setup complete at $(date)"
EOF
  )

  tags = merge(local.common_tags, {
    Name                                          = "${local.eks_cluster_name}-node-${count.index + 1}"
    Role                                          = "eks-node"
    "kubernetes.io/cluster/${local.eks_cluster_name}" = "owned"
  })

  depends_on = [
    aws_eks_cluster.this,
    aws_iam_role_policy_attachment.eks_worker_node_policy,
    aws_iam_role_policy_attachment.eks_cni_policy,
    aws_iam_role_policy_attachment.eks_container_registry,
  ]

  lifecycle {
    ignore_changes = [ami]
  }
}

# Create aws-auth ConfigMap to authorize nodes to join cluster
resource "null_resource" "eks_aws_auth" {
  count = var.create_eks ? 1 : 0

  provisioner "local-exec" {
    command = <<-EOT
      # Wait for cluster to be ready
      aws --profile ${var.aws_profile} --region ${var.aws_region} eks wait cluster-active --name ${local.eks_cluster_name}

      # Update kubeconfig
      aws --profile ${var.aws_profile} --region ${var.aws_region} eks update-kubeconfig --name ${local.eks_cluster_name} --kubeconfig ${path.module}/../kubeconfig

      # Apply aws-auth ConfigMap
      cat <<'EOF' | KUBECONFIG=${path.module}/../kubeconfig kubectl apply -f -
apiVersion: v1
kind: ConfigMap
metadata:
  name: aws-auth
  namespace: kube-system
data:
  mapRoles: |
    - rolearn: ${aws_iam_role.eks_node[0].arn}
      username: system:node:{{EC2PrivateDNSName}}
      groups:
        - system:bootstrappers
        - system:nodes
EOF
    EOT
  }

  depends_on = [
    aws_eks_cluster.this,
    aws_iam_role.eks_node,
  ]
}

# Generate kubeconfig
resource "local_file" "kubeconfig" {
  count    = var.create_eks ? 1 : 0
  filename = "${path.module}/../kubeconfig"
  content  = <<-EOF
    apiVersion: v1
    kind: Config
    clusters:
    - cluster:
        server: ${aws_eks_cluster.this[0].endpoint}
        certificate-authority-data: ${aws_eks_cluster.this[0].certificate_authority[0].data}
      name: ${local.eks_cluster_name}
    contexts:
    - context:
        cluster: ${local.eks_cluster_name}
        user: ${local.eks_cluster_name}
      name: ${local.eks_cluster_name}
    current-context: ${local.eks_cluster_name}
    users:
    - name: ${local.eks_cluster_name}
      user:
        exec:
          apiVersion: client.authentication.k8s.io/v1beta1
          command: aws
          args:
            - --profile
            - ${var.aws_profile}
            - --region
            - ${var.aws_region}
            - eks
            - get-token
            - --cluster-name
            - ${local.eks_cluster_name}
  EOF

  file_permission = "0600"
}

# Output EKS node IPs for ansible inventory
output "eks_node_private_ips" {
  description = "Private IPs of EKS nodes"
  value       = var.create_eks ? aws_instance.eks_node[*].private_ip : []
}

output "eks_node_public_ips" {
  description = "Public IPs of EKS nodes (if available)"
  value       = var.create_eks ? aws_instance.eks_node[*].public_ip : []
}
