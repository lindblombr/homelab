#!/bin/bash

set -Eeu

BASE_DIR=$( cd -- "$( dirname -- "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )

sudo dnf install -y golang

# Install kubectl if it is not present
if ! [[ -f /usr/local/bin/kubectl ]]; then
  curl -LO "https://dl.k8s.io/release/$(curl -L -s https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
  curl -LO "https://dl.k8s.io/release/$(curl -L -s https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl.sha256"
  echo "$(cat kubectl.sha256)  kubectl" | sha256sum --check
  sudo install -o root -g root -m 0755 kubectl /usr/local/bin/kubectl
fi

PATH=${PATH}:${HOME}/go

# allow firewall for api server and ingress ports 
sudo firewall-cmd --add-port=8080/tcp --permanent
sudo firewall-cmd --add-port=8443/tcp --permanent
sudo firewall-cmd --reload

if ! [[ -f /etc/sysctl.d/99-inotify.conf ]]; then
  cat <<EOF | sudo tee /etc/sysctl.d/99-inotify.conf
fs.inotify.max_user_instances=8192
fs.inotify.max_user_watches=524288
EOF
fi

sudo sysctl --system

# Create hostPath volume directories
sudo mkdir -p /data/hostpath
sudo chown ${USER}:${USER} /data/hostpath

if ! [[ -f /usr/local/bin/flux ]]; then
  curl -s https://fluxcd.io/install.sh | sudo bash
fi

flux install

if ! kubectl -n flux-system get secret homelab -o name; then
  flux create secret git homelab --url=ssh://git@github.com/lindblombr/homelab --ssh-key-algorithm=ecdsa --ssh-ecdsa-curve=p521
fi
flux create source git homelab --url=ssh://git@github.com/lindblombr/homelab --branch main --secret-ref homelab
flux create kustomization homelab-stage1 --source=GitRepository/homelab --path=./stage1 --prune=true --interval=5m
