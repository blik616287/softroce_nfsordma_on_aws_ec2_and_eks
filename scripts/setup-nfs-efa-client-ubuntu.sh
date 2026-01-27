#!/bin/bash
# NFS Client with EFA/RDMA Setup Script for Ubuntu 22.04
# Run this script on EFA-enabled client instances

set -e

NFS_SERVER_IP="${1:-172.31.5.62}"

echo "=== Step 1: Update system and install dependencies ==="
sudo apt-get update
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y \
    build-essential dkms linux-headers-$(uname -r) \
    linux-modules-extra-$(uname -r) \
    nfs-common rdma-core ibverbs-utils

echo "=== Step 2: Install EFA Software ==="
cd /tmp
curl -O https://efa-installer.amazonaws.com/aws-efa-installer-latest.tar.gz
tar -xf aws-efa-installer-latest.tar.gz
cd aws-efa-installer
sudo ./efa_installer.sh -y

echo "=== Step 3: Load RDMA and NFSoRDMA client modules ==="
sudo depmod -a
sudo modprobe rdma_cm
sudo modprobe xprtrdma

# Persist modules
cat << 'EOF' | sudo tee /etc/modules-load.d/rdma-nfs.conf
rdma_cm
xprtrdma
EOF

echo "=== Step 4: Create mount point ==="
sudo mkdir -p /mnt/nfs

echo "=== Step 5: Mount NFS with RDMA ==="
echo "Mounting NFS via RDMA from ${NFS_SERVER_IP}..."
sudo mount -t nfs -o proto=rdma,port=20049,vers=4.1 ${NFS_SERVER_IP}:/nfs/data/exports /mnt/nfs

echo ""
echo "=== Verification ==="
echo "--- Mount Status ---"
mount | grep nfs

echo ""
echo "--- RDMA Link ---"
sudo rdma link show

echo ""
echo "=== Client Setup Complete ==="
echo "NFS mounted at /mnt/nfs using RDMA transport"
echo ""
echo "To add to fstab for persistence:"
echo "${NFS_SERVER_IP}:/nfs/data/exports /mnt/nfs nfs proto=rdma,port=20049,vers=4.1,_netdev 0 0"
