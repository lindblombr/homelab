#!/usr/bin/env bash
set -euo pipefail

# Ensure the script is run by a standard user (not root) so ~/.kube/config is placed properly
if [[ "$EUID" -eq 0 ]]; then
  echo "Error: Please run this script as a standard user with sudo privileges, not as root."
  exit 1
fi

# Verify sudo access up front
sudo -v

# Kubernetes minor version for pkgs.k8s.io (update to v1.34 or v1.35 as desired)
K8S_VERSION="v1.35"
POD_CIDR="10.244.0.0/16"
SERVICE_CIDR="10.96.0.0/12"

echo "=== 1. Disabling ZRAM swap ==="
sudo swapoff -a
if rpm -q zram-generator-defaults &>/dev/null; then
  sudo dnf remove -y zram-generator-defaults
fi

echo "=== 2. Configuring kernel modules and sysctl ==="
cat <<EOF | sudo tee /etc/modules-load.d/k8s.conf >/dev/null
overlay
br_netfilter
EOF

sudo modprobe overlay
sudo modprobe br_netfilter

cat <<EOF | sudo tee /etc/sysctl.d/k8s.conf >/dev/null
net.bridge.bridge-nf-call-iptables  = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward                 = 1
EOF

sudo sysctl --system >/dev/null

echo "=== 3. Configuring firewalld ==="
if systemctl is-active --quiet firewalld; then
  sudo firewall-cmd --permanent --add-port=6443/tcp
  sudo firewall-cmd --permanent --add-port=2379-2380/tcp
  sudo firewall-cmd --permanent --add-port=10250/tcp
  sudo firewall-cmd --permanent --add-port=10257/tcp
  sudo firewall-cmd --permanent --add-port=10259/tcp
  sudo firewall-cmd --permanent --add-port=8472/udp
  sudo firewall-cmd --permanent --zone=trusted --add-source="${POD_CIDR}"
  sudo firewall-cmd --permanent --zone=trusted --add-source="${SERVICE_CIDR}"
  sudo firewall-cmd --reload
else
  echo "firewalld is not active; skipping firewall rules."
fi

echo "=== 4. Installing and configuring containerd ==="
sudo dnf install -y containerd
sudo mkdir -p /etc/containerd
containerd config default | sudo tee /etc/containerd/config.toml >/dev/null
sudo sed -i 's/SystemdCgroup = false/SystemdCgroup = true/' /etc/containerd/config.toml
sudo systemctl enable --now containerd

echo "=== 5. Adding Kubernetes repository and installing kubeadm, kubelet, kubectl ==="
cat <<EOF | sudo tee /etc/yum.repos.d/kubernetes.repo >/dev/null
[kubernetes]
name=Kubernetes
baseurl=https://k8s.io{K8S_VERSION}/rpm/
enabled=1
gpgcheck=1
gpgkey=https://k8s.io{K8S_VERSION}/rpm/repodata/repomd.xml.key
exclude=kubelet kubeadm kubectl cri-tools kubernetes-cni
EOF

sudo dnf install -y kubelet kubeadm kubectl --setopt=disable_excludes=kubernetes
sudo systemctl enable --now kubelet

echo "=== 6. Initializing single-node Kubernetes cluster ==="
sudo kubeadm init --pod-network-cidr="${POD_CIDR}" --service-cidr="${SERVICE_CIDR}"

echo "=== 7. Configuring kubectl for user: $USER ==="
mkdir -p "$HOME/.kube"
sudo cp -f /etc/kubernetes/admin.conf "$HOME/.kube/config"
sudo chown "$(id -u):$(id -g)" "$HOME/.kube/config"

# 2. Ensure /opt/cni/bin exists
sudo mkdir -p /opt/cni/bin

# 3. Symlink all Fedora CNI binaries (including loopback, bridge, host-local, portmap) into /opt/cni/bin
sudo ln -sf /usr/libexec/cni/* /opt/cni/bin/

echo "=== 8. Installing Flannel CNI and untainting control-plane node ==="
kubectl apply -f https://github.com/flannel-io/flannel/releases/latest/download/kube-flannel.yml
kubectl taint nodes --all node-role.kubernetes.io/control-plane- || true

echo "=== Setup complete! Verifying node status... ==="
kubectl get nodes -o wide
