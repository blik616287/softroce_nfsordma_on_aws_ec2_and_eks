all:
  vars:
    ansible_user: ubuntu
    ansible_ssh_private_key_file: ${ssh_key_file}
    ansible_ssh_common_args: '-o StrictHostKeyChecking=no'
    nfs_server_ip: ${server_private_ip}
    nfs_export_path: /nfs/data/exports
    nfs_mount_point: /mnt/nfs
    subnet_cidr: ${subnet_cidr}

nfs_servers:
  hosts:
    nfs-server:
      ansible_host: ${server_public_ip}
      private_ip: ${server_private_ip}

nfs_clients:
  hosts:
%{ for idx, ip in client_public_ips ~}
    nfs-client-${idx + 1}:
      ansible_host: ${ip}
      private_ip: ${client_private_ips[idx]}
%{ endfor ~}
