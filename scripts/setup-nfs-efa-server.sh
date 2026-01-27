#!/bin/bash
# NFS Server with EFA/RDMA Setup Script
# Run this script on the nfs-efa-server EC2 instance

set -e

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

echo "=== Step 3: Load NFSoRDMA Server Module ==="
sudo modprobe svcrdma
echo "svcrdma" | sudo tee /etc/modules-load.d/nfs-rdma.conf

echo "=== Step 4: Format and Mount EBS Volume ==="
# Wait for device to be available
while [ ! -b /dev/nvme1n1 ]; do
    echo "Waiting for /dev/nvme1n1..."
    sleep 2
done

sudo mkfs.xfs /dev/nvme1n1
sudo mkdir -p /nfs/data
sudo mount /dev/nvme1n1 /nfs/data
echo "/dev/nvme1n1 /nfs/data xfs defaults,nofail 0 2" | sudo tee -a /etc/fstab

echo "=== Step 5: Install and Configure NFS Server ==="
sudo dnf install -y nfs-utils

# Create exports directory
sudo mkdir -p /nfs/data/exports
sudo chmod 755 /nfs/data/exports

# Configure NFS exports (allow subnet)
echo "/nfs/data/exports 172.31.0.0/20(rw,sync,no_subtree_check,no_root_squash)" | sudo tee /etc/exports

# Enable and start NFS services
sudo systemctl enable --now rpcbind
sudo systemctl enable --now nfs-server

# Apply exports
sudo exportfs -rav

echo "=== Step 6: Enable RDMA on NFS Server ==="
# Configure NFS to listen on RDMA port
sudo mkdir -p /etc/nfs.conf.d
cat << 'EOF' | sudo tee /etc/nfs.conf.d/rdma.conf
[nfsd]
rdma=y
rdma-port=20049
EOF

# Restart NFS to apply RDMA config
sudo systemctl restart nfs-server

# Add RDMA port listener
echo "rdma 20049" | sudo tee /proc/fs/nfsd/portlist

echo "=== Step 7: Verification ==="
echo ""
echo "--- EFA Device Check ---"
fi_info -p efa 2>/dev/null | head -20 || echo "EFA info not available yet"

echo ""
echo "--- RDMA Devices ---"
ibv_devices 2>/dev/null || echo "RDMA devices not available yet"

echo ""
echo "--- NFS Exports ---"
showmount -e localhost

echo ""
echo "--- NFS RDMA Port ---"
cat /proc/fs/nfsd/portlist

echo ""
echo "=== Setup Complete ==="
echo ""
echo "Server Private IP: $(hostname -I | awk '{print $1}')"
echo ""
echo "Clients can mount with:"
echo "  TCP:  mount -t nfs -o vers=4.1 $(hostname -I | awk '{print $1}'):/nfs/data/exports /mnt/nfs"
echo "  RDMA: mount -t nfs -o proto=rdma,port=20049,vers=4.1 $(hostname -I | awk '{print $1}'):/nfs/data/exports /mnt/nfs"
