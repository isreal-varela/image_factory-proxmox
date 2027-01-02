#!/bin/bash
# Apply the DISA STIG profile with oscap, minus the rules this lab skips
set -euo pipefail

SKIP=(
  # Unattended Ansible and the later Packer steps need NOPASSWD sudo
  sudo_remove_nopasswd
  # FIPS stays off (kickstart sets fips=0)
  sysctl_crypto_fips_enabled
  configure_crypto_policy
  # fapolicyd can block our own tools
  package_fapolicyd_installed
  service_fapolicyd_enabled
  fapolicy_default_deny
  # usbguard has little value on a VM
  package_usbguard_installed
  service_usbguard_enabled
  usbguard_generate_policy
  configure_usbguard_auditbackend
)

sudo dnf install -y openscap-scanner scap-security-guide

args=()
for rule in "${SKIP[@]}"; do
  args+=(--skip-rule "xccdf_org.ssgproject.content_rule_${rule}")
done

# oscap exits 2 when some rules still fail; only other non-zero codes are errors
rc=0
sudo oscap xccdf eval --remediate \
  --profile xccdf_org.ssgproject.content_profile_stig \
  "${args[@]}" \
  --report /tmp/stig-report.html \
  /usr/share/xml/scap/ssg/content/ssg-rl10-ds.xml || rc=$?
(( rc == 0 || rc == 2 )) || exit "$rc"

sudo chmod 0644 /tmp/stig-report.html # hardened umask would block the download

# Findings the oscap remediation leaves behind
# Skeleton dotfiles, so users created on first boot get compliant modes
sudo chmod o= /etc/skel/.bash*
sudo find /home -maxdepth 2 -type f -name '.*' -exec chmod o= {} +
# Chrony: "server" directive instead of "pool"; four names keep redundancy
sudo sed -i -E 's/^pool 2\.(rocky\.pool\.ntp\.org.*)/server 0.\1\nserver 1.\1\nserver 2.\1\nserver 3.\1/' /etc/chrony.conf
# Postfix (pulled in by the profile): no open relay
sudo postconf -e 'smtpd_client_restrictions = permit_mynetworks,reject'
# GRUB superuser must not be "root"; this is the username asked for when editing boot entries
sudo sed -i 's/set superusers="root"/set superusers="bootadmin"/; s/password_pbkdf2 root /password_pbkdf2 bootadmin /' /etc/grub.d/01_users
sudo grub2-mkconfig -o /boot/grub2/grub.cfg

# Exempt the automation account from password expiry, so clones don't lock Ansible out
sudo chage --maxdays -1 --inactive -1 ansible
