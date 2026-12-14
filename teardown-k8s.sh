#!/usr/bin/env bash
set -euo pipefail

if [[ "$EUID" -eq 0 ]]; then
  echo "Error: Please run this script as a standard user with sudo privileges, not as root."
  exit 1
fi

sudo -v

POD_CIDR="10.244.0.0/16"
SERVICE_CIDR="10.96.0.0/12"

echo "=== 1. Resetting kubeadm cluster ==="
if command -v kubeadm &>/dev/null; then
  sudo kubeadm reset -f || true
fi

echo "=== 2. Stopping and disabling Kubernetes and containerd services ==="
sudo systemctl disable --now kubelet 2>/dev/null || true
sudo systemctl disable --now containerd 2>/dev/null || true

echo "=== 3. Cleaning up CNI network interfaces and iptables rules ==="
sudo ip link delete cni0 2>/dev/null || true
sudo ip link delete flannel.1 2>/dev/null || true
sudo rm -rf /etc/cni/net.d /opt/cni/bin /var/lib/cni/
sudo iptables -F && sudo iptables -t nat -F && sudo iptables -t mangle -F && sudo iptables -X

echo "=== 4. Removing Kubernetes and containerd packages ==="
sudo dnf remove -y kubelet kubeadm kubectl containerd containernetworking-plugins 2>/dev/null || true
sudo rm -f /etc/yum.repos.d/kubernetes.repo

echo "=== 5. Removing configuration files and cluster state ==="
sudo rm -rf /etc/kubernetes /var/lib/kubelet /var/lib/etcd /etc/containerd
sudo rm -f /etc/modules-load.d/k8s.conf /etc/sysctl.d/k8s.conf
sudo sysctl --system >/dev/null
rm -rf "$HOME/.kube"

echo "=== 6. Reverting firewalld rules ==="
if systemctl is-active --quiet firewalld; then
  sudo firewall-cmd --permanent --remove-port=6443/tcp || true
  sudo firewall-cmd --permanent --remove-port=2379-2380/tcp || true
  sudo firewall-cmd --permanent --remove-port=10250/tcp || true
  sudo firewall-cmd --permanent --remove-port=10257/tcp || true
  sudo firewall-cmd --permanent --remove-port=10259/tcp || true
  sudo firewall-cmd --permanent --remove-port=8472/udp || true
  sudo firewall-cmd --permanent --zone=trusted --remove-source="${POD_CIDR}" || true
  sudo firewall-cmd --permanent --zone=trusted --remove-source="${SERVICE_CIDR}" || true
  sudo firewall-cmd --reload
fi

echo "=== 7. Re-enabling Fedora ZRAM swap ==="
sudo dnf install -y zram-generator-defaults
sudo systemctl daemon-reload
sudo systemctl start systemd-zram-setup@zram0.service 2>/dev/null || true

echo "=== Teardown complete! ==="
