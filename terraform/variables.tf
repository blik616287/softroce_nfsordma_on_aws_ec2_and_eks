variable "aws_profile" {
  description = "AWS CLI profile to use"
  type        = string
  default     = "default"
}

variable "aws_region" {
  description = "AWS region"
  type        = string
  default     = "us-east-2"
}

variable "vpc_id" {
  description = "VPC ID to deploy into (leave empty to use default VPC)"
  type        = string
  default     = ""
}

variable "subnet_id" {
  description = "Subnet ID to deploy into (leave empty to use first available)"
  type        = string
  default     = ""
}

variable "instance_type" {
  description = "EC2 instance type (must support EFA)"
  type        = string
  default     = "c5n.9xlarge"
}

variable "key_name" {
  description = "Name of the SSH key pair"
  type        = string
  default     = "nfs-efa-key"
}

variable "nfs_volume_size" {
  description = "Size of NFS data volume in GB"
  type        = number
  default     = 500
}

variable "nfs_volume_type" {
  description = "EBS volume type for NFS data"
  type        = string
  default     = "gp3"
}

variable "nfs_volume_iops" {
  description = "IOPS for NFS data volume (gp3/io1/io2)"
  type        = number
  default     = 3000
}

variable "nfs_volume_throughput" {
  description = "Throughput in MB/s for NFS data volume (gp3 only)"
  type        = number
  default     = 125
}

variable "allowed_ssh_cidr" {
  description = "CIDR block allowed for SSH access"
  type        = string
  default     = "0.0.0.0/0"
}

variable "environment" {
  description = "Environment name for tagging"
  type        = string
  default     = "dev"
}

variable "project" {
  description = "Project name for tagging"
  type        = string
  default     = "nfs-rdma"
}

variable "num_clients" {
  description = "Number of NFS client instances to create"
  type        = number
  default     = 1
}

# EKS Configuration
variable "create_eks" {
  description = "Whether to create an EKS cluster for testing"
  type        = bool
  default     = false
}

variable "eks_version" {
  description = "Kubernetes version for EKS"
  type        = string
  default     = "1.29"
}

variable "eks_node_instance_type" {
  description = "Instance type for EKS worker nodes (must support EFA for RDMA)"
  type        = string
  default     = "c5n.9xlarge"
}

variable "eks_node_count" {
  description = "Number of EKS worker nodes"
  type        = number
  default     = 2
}
