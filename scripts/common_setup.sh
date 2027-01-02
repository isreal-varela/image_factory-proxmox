#!/bin/bash
# Seal the image so every clone gets its own identity
set -euo pipefail

sudo rm -f /tmp/stig-report.html # already copied to the build host

. /etc/os-release
if [[ $ID == rocky && $VERSION_ID == 10* ]]; then
  echo ">>> Removing old kernels"
  old=$(dnf repoquery --installonly --latest-limit=-1 -q)
  if [[ -n $old ]]; then
    sudo dnf -y remove $old # unquoted: one argument per package
  fi
fi

echo ">>> Cleaning dnf cache"
sudo dnf clean all
sudo rm -rf /var/cache/dnf

echo ">>> Resetting cloud-init, SSH host keys, machine ID and random seed"
sudo cloud-init clean --logs --seed
sudo rm -f /etc/ssh/ssh_host_*   # regenerated on first boot
sudo truncate -s 0 /etc/machine-id
sudo rm -f /var/lib/systemd/random-seed

echo ">>> Truncating logs and shell history (keep last)"
sudo find /var/log -type f -exec truncate -s 0 {} +
sudo rm -f /root/.bash_history /home/*/.bash_history
