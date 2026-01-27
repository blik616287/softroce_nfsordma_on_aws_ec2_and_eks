#!/bin/bash
# NFS Server with EFA/RDMA Setup Script for Ubuntu 22.04
# Run this script on the nfs-efa-server EC2 instance

set -e

echo "=== Step 1: Update system and install dependencies ==="
sudo apt-get update
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y \
    build-essential dkms linux-headers-$(uname -r) \
    linux-modules-extra-$(uname -r) \
    nfs-kernel-server nfs-common rdma-core ibverbs-utils

echo "=== Step 2: Install EFA Software ==="
cd /tmp
curl -O https://efa-installer.amazonaws.com/aws-efa-installer-latest.tar.gz
tar -xf aws-efa-installer-latest.tar.gz
cd aws-efa-installer
sudo ./efa_installer.sh -y

echo "=== Step 3: Load RDMA and NFSoRDMA modules ==="
sudo depmod -a
sudo modprobe rdma_cm
sudo modprobe svcrdma
sudo modprobe xprtrdma

# Persist modules
cat << 'EOF' | sudo tee /etc/modules-load.d/rdma-nfs.conf
rdma_cm
svcrdma
xprtrdma
EOF

echo "=== Step 4: Format and mount EBS volume ==="
# Wait for device
while [ ! -b /dev/nvme1n1 ]; do
    echo "Waiting for /dev/nvme1n1..."
    sleep 2
done

# Check if already formatted
if ! sudo blkid /dev/nvme1n1 > /dev/null 2>&1; then
    echo "Formatting volume..."
    sudo mkfs.xfs /dev/nvme1n1
fi

sudo mkdir -p /nfs/data
sudo mount /dev/nvme1n1 /nfs/data

# Add to fstab
grep -q "/dev/nvme1n1" /etc/fstab || echo "/dev/nvme1n1 /nfs/data xfs defaults,nofail 0 2" | sudo tee -a /etc/fstab

echo "=== Step 5: Configure NFS exports ==="
sudo mkdir -p /nfs/data/exports
sudo chmod 755 /nfs/data/exports

echo "/nfs/data/exports 172.31.0.0/20(rw,sync,no_subtree_check,no_root_squash)" | sudo tee /etc/exports

echo "=== Step 6: Configure NFS with RDMA ==="
sudo mkdir -p /etc/nfs.conf.d
cat << 'EOF' | sudo tee /etc/nfs.conf.d/rdma.conf
[nfsd]
rdma=y
rdma-port=20049
EOF

echo "=== Step 7: Start NFS server ==="
sudo systemctl enable --now nfs-kernel-server
sudo exportfs -rav
sudo systemctl restart nfs-kernel-server

# Enable RDMA port listener
echo "rdma 20049" | sudo tee /proc/fs/nfsd/portlist 2>/dev/null || true

echo "=== Verification ==="
echo ""
echo "--- EFA Device ---"
/opt/amazon/efa/bin/fi_info -p efa 2>&1 | head -10

echo ""
echo "--- RDMA Link ---"
sudo rdma link show

echo ""
echo "--- NFS Exports ---"
showmount -e localhost

echo ""
echo "--- NFS Transport Ports ---"
cat /proc/fs/nfsd/portlist

echo ""
echo "=== SETUP COMPLETE ==="
echo "Server Private IP: $(hostname -I | awk '{print $1}')"
echo ""
echo "Clients can mount with:"
echo "  TCP:  mount -t nfs -o vers=4.1 $(hostname -I | awk '{print $1}'):/nfs/data/exports /mnt/nfs"
echo "  RDMA: mount -t nfs -o proto=rdma,port=20049,vers=4.1 $(hostname -I | awk '{print $1}'):/nfs/data/exports /mnt/nfs"
