apiVersion: v1
kind: ConfigMap
metadata:
  name: nfs-config
  namespace: nfs-test
data:
  NFS_SERVER: "${nfs_server_ip}"
  NFS_EXPORT: "/nfs/data/exports"
  NFS_MOUNT_POINT: "/mnt/nfs"
  RDMA_PORT: "20049"
