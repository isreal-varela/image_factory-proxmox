packer {
  required_plugins {
    proxmox = {
      version = ">= 1.1.8"
      source  = "github.com/hashicorp/proxmox"
    }
  }
}

locals {
  # Hardware Profiles (DRY sizing)
  sizes = {
    "small"  = { cores = 1, memory = 2048, disk = "20G" }
    "medium" = { cores = 2, memory = 4096, disk = "50G" }
    "large"  = { cores = 4, memory = 8192, disk = "120G" }
    "xl"     = { cores = 8, memory = 16384, disk = "250G" }
    "2xl"    = { cores = 16, memory = 32768, disk = "500G" }
  }

  # ISO Mapping
  iso_map = {
    "rocky-9"  = "local:iso/Rocky-9.9-x86_64-dvd.iso"
    "rocky-10" = "local:iso/Rocky-10.3-x86_64-dvd1.iso"
    "rhel-9"   = "local:iso/rhel-9.6-x86_64-boot.iso"
    "rhel-10"  = "local:iso/rhel-10.2-x86_64-dvd.iso"
  }

  # Determine final values
  current_size = local.sizes[var.size]
  current_iso  = local.iso_map["${var.distro}-${var.version}"]

  # One-element list turns the hardening steps on
  harden = var.distro == "rocky" && var.version == "10" ? [1] : []

  # Kickstart URL shared by all boot styles
  ks_url = "http://{{ .HTTPIP }}:{{ .HTTPPort }}/${var.distro}-${var.version}-ks.cfg"

  # UEFI/GRUB (EL9 and EL10): pick "Install" (skip media test), edit the kernel line, boot
  boot_command = [
    "<up>e<down><down><end> inst.text inst.ks=${local.ks_url}<leftCtrlOn>x<leftCtrlOff>"
  ]
}

source "proxmox-iso" "factory" {
  proxmox_url              = var.proxmox_url
  insecure_skip_tls_verify = true
  username                 = var.proxmox_api_token_id
  token                    = var.proxmox_api_token_secret

  node = var.proxmox_node

  vm_id                = var.vm_id
  vm_name              = "${var.distro}-${var.version}-${var.size}"
  template_description = "${var.distro}-${var.version}, generated on ${timestamp()}"

  # Dynamic Hardware from our map
  cores  = local.current_size.cores
  memory = local.current_size.memory

  cpu_type = "host"
  os       = "l26"

  # UEFI
  bios    = "ovmf"
  machine = "q35"
  efi_config {
    efi_storage_pool  = var.proxmox_storage
    efi_type          = "4m"
    pre_enrolled_keys = true # Secure Boot
  }

  cloud_init              = true
  cloud_init_storage_pool = var.proxmox_storage
  cloud_init_disk_type    = "scsi"

  boot_iso {
    type         = "sata"
    index        = 0
    iso_file     = local.current_iso
    unmount      = true
    iso_checksum = "none"
  }

  disks {
    disk_size    = local.current_size.disk
    storage_pool = var.proxmox_storage
    type         = "scsi"
  }

  scsi_controller = "virtio-scsi-single"

  network_adapters {
    bridge = var.proxmox_network
    model  = "virtio"
  }

  boot = "order=scsi0;sata0" # empty disk falls through to the ISO

  # Define the port range for the Kickstart server
  http_port_min  = 8800
  http_port_max  = 8800
  http_directory = "http"

  boot_wait    = "10s"
  boot_command = local.boot_command

  # Proxmox API task timeout (VM stop/start, template conversion) - default 1m is
  # tight on a loaded node; the post-install reboot itself takes ~60-90s.
  task_timeout = "5m"

  # SSH for provisioning
  ssh_username = var.ssh_username
  ssh_password = var.ssh_password # Defined in your Kickstart
  ssh_timeout  = "20m"
}

build {
  sources = ["source.proxmox-iso.factory"]

  # STIG hardening (Rocky 10 only); runs before the cleanup script
  dynamic "provisioner" {
    for_each = local.harden
    labels   = ["shell"]
    content {
      script = "scripts/harden.sh"
    }
  }

  dynamic "provisioner" {
    for_each = local.harden
    labels   = ["file"]
    content {
      direction   = "download"
      source      = "/tmp/stig-report.html"
      destination = "reports/stig-${var.distro}-${var.version}-${var.size}.html"
    }
  }

  # Common provisioning for ALL distros
  provisioner "shell" {
    script = "scripts/common_setup.sh"
  }
}
