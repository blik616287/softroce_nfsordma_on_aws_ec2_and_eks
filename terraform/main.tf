terraform {
  required_version = ">= 1.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.0"
    }
    null = {
      source  = "hashicorp/null"
      version = "~> 3.0"
    }
  }
}

provider "aws" {
  profile = var.aws_profile
  region  = var.aws_region
}

# Data sources
data "aws_vpc" "selected" {
  id      = var.vpc_id != "" ? var.vpc_id : null
  default = var.vpc_id == "" ? true : false
}

data "aws_subnets" "available" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.selected.id]
  }
}

data "aws_subnet" "selected" {
  id = var.subnet_id != "" ? var.subnet_id : data.aws_subnets.available.ids[0]
}

# Get latest Ubuntu 22.04 AMI
data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"] # Canonical

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# Local values
locals {
  common_tags = {
    Project     = var.project
    Environment = var.environment
    ManagedBy   = "terraform"
  }

  subnet_cidr = data.aws_subnet.selected.cidr_block
}

# SSH Key Pair
resource "tls_private_key" "ssh" {
  algorithm = "RSA"
  rsa_bits  = 4096
}

resource "aws_key_pair" "this" {
  key_name   = var.key_name
  public_key = tls_private_key.ssh.public_key_openssh

  tags = merge(local.common_tags, {
    Name = var.key_name
  })
}

resource "local_file" "private_key" {
  content         = tls_private_key.ssh.private_key_pem
  filename        = "${path.module}/../${var.key_name}.pem"
  file_permission = "0600"
}

# Placement Group for EFA
resource "aws_placement_group" "efa" {
  name     = "${var.project}-efa-placement"
  strategy = "cluster"

  tags = merge(local.common_tags, {
    Name = "${var.project}-efa-placement"
  })
}

# Security Group
resource "aws_security_group" "nfs_efa" {
  name        = "${var.project}-nfs-efa-sg"
  description = "Security group for NFS server with EFA/RDMA"
  vpc_id      = data.aws_vpc.selected.id

  # SSH
  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.allowed_ssh_cidr]
  }

  # NFS TCP
  ingress {
    description = "NFS TCP"
    from_port   = 2049
    to_port     = 2049
    protocol    = "tcp"
    cidr_blocks = [local.subnet_cidr]
  }

  # NFS UDP
  ingress {
    description = "NFS UDP"
    from_port   = 2049
    to_port     = 2049
    protocol    = "udp"
    cidr_blocks = [local.subnet_cidr]
  }

  # NFSoRDMA
  ingress {
    description = "NFSoRDMA"
    from_port   = 20049
    to_port     = 20049
    protocol    = "tcp"
    cidr_blocks = [local.subnet_cidr]
  }

  # Portmapper TCP
  ingress {
    description = "Portmapper TCP"
    from_port   = 111
    to_port     = 111
    protocol    = "tcp"
    cidr_blocks = [local.subnet_cidr]
  }

  # Portmapper UDP
  ingress {
    description = "Portmapper UDP"
    from_port   = 111
    to_port     = 111
    protocol    = "udp"
    cidr_blocks = [local.subnet_cidr]
  }

  # Mountd TCP
  ingress {
    description = "Mountd TCP"
    from_port   = 20048
    to_port     = 20048
    protocol    = "tcp"
    cidr_blocks = [local.subnet_cidr]
  }

  # Mountd UDP
  ingress {
    description = "Mountd UDP"
    from_port   = 20048
    to_port     = 20048
    protocol    = "udp"
    cidr_blocks = [local.subnet_cidr]
  }

  # Self-referencing rule for EFA/RDMA traffic
  ingress {
    description = "EFA/RDMA intra-cluster"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    self        = true
  }

  # Egress - allow all
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(local.common_tags, {
    Name = "${var.project}-nfs-efa-sg"
  })
}

# NFS Server Instance
resource "aws_instance" "nfs_server" {
  ami           = data.aws_ami.ubuntu.id
  instance_type = var.instance_type
  key_name      = aws_key_pair.this.key_name

  placement_group = aws_placement_group.efa.id

  network_interface {
    network_interface_id = aws_network_interface.nfs_server_efa.id
    device_index         = 0
  }

  root_block_device {
    volume_size = 30
    volume_type = "gp3"
    encrypted   = true

    tags = merge(local.common_tags, {
      Name = "${var.project}-nfs-server-root"
    })
  }

  tags = merge(local.common_tags, {
    Name = "${var.project}-nfs-server"
    Role = "nfs-server"
  })

  lifecycle {
    ignore_changes = [ami]
  }
}

# EFA Network Interface for NFS Server
resource "aws_network_interface" "nfs_server_efa" {
  subnet_id       = data.aws_subnet.selected.id
  security_groups = [aws_security_group.nfs_efa.id]
  interface_type  = "efa"

  tags = merge(local.common_tags, {
    Name = "${var.project}-nfs-server-efa"
  })
}

# EBS Volume for NFS Data
resource "aws_ebs_volume" "nfs_data" {
  availability_zone = data.aws_subnet.selected.availability_zone
  size              = var.nfs_volume_size
  type              = var.nfs_volume_type
  iops              = var.nfs_volume_type == "gp3" || var.nfs_volume_type == "io1" || var.nfs_volume_type == "io2" ? var.nfs_volume_iops : null
  throughput        = var.nfs_volume_type == "gp3" ? var.nfs_volume_throughput : null
  encrypted         = true

  tags = merge(local.common_tags, {
    Name = "${var.project}-nfs-data"
  })
}

resource "aws_volume_attachment" "nfs_data" {
  device_name = "/dev/xvdf"
  volume_id   = aws_ebs_volume.nfs_data.id
  instance_id = aws_instance.nfs_server.id
}

# NFS Client Instances
resource "aws_instance" "nfs_client" {
  count = var.num_clients

  ami           = data.aws_ami.ubuntu.id
  instance_type = var.instance_type
  key_name      = aws_key_pair.this.key_name

  placement_group = aws_placement_group.efa.id

  network_interface {
    network_interface_id = aws_network_interface.nfs_client_efa[count.index].id
    device_index         = 0
  }

  root_block_device {
    volume_size = 30
    volume_type = "gp3"
    encrypted   = true

    tags = merge(local.common_tags, {
      Name = "${var.project}-nfs-client-${count.index + 1}-root"
    })
  }

  tags = merge(local.common_tags, {
    Name = "${var.project}-nfs-client-${count.index + 1}"
    Role = "nfs-client"
  })

  lifecycle {
    ignore_changes = [ami]
  }
}

# EFA Network Interfaces for Clients
resource "aws_network_interface" "nfs_client_efa" {
  count = var.num_clients

  subnet_id       = data.aws_subnet.selected.id
  security_groups = [aws_security_group.nfs_efa.id]
  interface_type  = "efa"

  tags = merge(local.common_tags, {
    Name = "${var.project}-nfs-client-${count.index + 1}-efa"
  })
}

# Elastic IPs for public access
resource "aws_eip" "nfs_server" {
  domain = "vpc"

  tags = merge(local.common_tags, {
    Name = "${var.project}-nfs-server-eip"
  })
}

resource "aws_eip_association" "nfs_server" {
  allocation_id        = aws_eip.nfs_server.id
  network_interface_id = aws_network_interface.nfs_server_efa.id
}

resource "aws_eip" "nfs_client" {
  count  = var.num_clients
  domain = "vpc"

  tags = merge(local.common_tags, {
    Name = "${var.project}-nfs-client-${count.index + 1}-eip"
  })
}

resource "aws_eip_association" "nfs_client" {
  count                = var.num_clients
  allocation_id        = aws_eip.nfs_client[count.index].id
  network_interface_id = aws_network_interface.nfs_client_efa[count.index].id
}
