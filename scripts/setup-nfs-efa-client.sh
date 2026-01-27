#!/bin/bash
# NFS Client with EFA/RDMA Setup Script
# Run this script on EFA-enabled client instances

set -e

NFS_SERVER_IP="${1:-172.31.3.255}"

echo "=== Step 1: Install EFA Software ==="
cd /tmp
curl -O https://efa-installer.amazonaws.com/aws-efa-installer-latest.tar.gz
tar -xf aws-efa-installer-latest.tar.gz
cd aws-efa-installer
sudo ./efa_installer.sh -y

echo "=== Step 2: Load RDMA Kernel Modules ==="
sudo modprobe rdma_ucm
sudo modprobe ib_core
sudo modprobe ib_uverbs
sudo modprobe rdma_cm

# Persist modules
echo "rdma_ucm" | sudo tee /etc/modules-load.d/rdma.conf
echo "ib_core" | sudo tee -a /etc/modules-load.d/rdma.conf
echo "ib_uverbs" | sudo tee -a /etc/modules-load.d/rdma.conf
echo "rdma_cm" | sudo tee -a /etc/modules-load.d/rdma.conf

echo "=== Step 3: Load NFSoRDMA Client Module ==="
sudo modprobe xprtrdma
echo "xprtrdma" | sudo tee /etc/modules-load.d/nfs-rdma.conf

echo "=== Step 4: Install NFS Utilities ==="
sudo dnf install -y nfs-utils

echo "=== Step 5: Create Mount Point ==="
sudo mkdir -p /mnt/nfs

echo "=== Step 6: Test Mount with RDMA ==="
echo "Mounting NFS via RDMA..."
sudo mount -t nfs -o proto=rdma,port=20049,vers=4.1 ${NFS_SERVER_IP}:/nfs/data/exports /mnt/nfs

echo ""
echo "=== Verification ==="
echo "--- Mount Status ---"
mount | grep nfs

echo ""
echo "--- RDMA Devices ---"
ibv_devices 2>/dev/null || echo "RDMA devices not available"

echo ""
echo "=== Client Setup Complete ==="
echo "NFS mounted at /mnt/nfs using RDMA transport"
echo ""
echo "To add to fstab for persistence:"
echo "echo '${NFS_SERVER_IP}:/nfs/data/exports /mnt/nfs nfs proto=rdma,port=20049,vers=4.1,_netdev 0 0' | sudo tee -a /etc/fstab"
