terraform {
  required_version = ">= 1.9.0"
  required_providers {
    hcloud = {
      source  = "hetznercloud/hcloud"
      version = "~> 1.60"
    }
  }
}

variable "zone" { type = string }
variable "admin_cidr" {
  type = string
  validation {
    condition     = can(cidrnetmask(var.admin_cidr)) && endswith(var.admin_cidr, "/32")
    error_message = "Specify one trusted admin IPv4 address with a /32 prefix."
  }
}
variable "ssh_key_id" { type = number }
variable "revision" {
  type = string
  validation {
    condition     = can(regex("^[0-9a-f]{40}$", var.revision))
    error_message = "Pin the deployment repository commit."
  }
}

resource "hcloud_firewall" "private" {
  name = "zagreus-sync"
  rule {
    direction  = "in"
    protocol   = "tcp"
    port       = "22"
    source_ips = [var.admin_cidr]
  }
}

resource "hcloud_server" "sync" {
  name         = "zagreus-sync"
  server_type  = "cx23"
  image        = "ubuntu-24.04"
  ssh_keys     = [var.ssh_key_id]
  firewall_ids = [hcloud_firewall.private.id]
  user_data    = templatefile("${path.module}/bootstrap.sh.tftpl", { revision = var.revision })
}

resource "hcloud_zone_rrset" "sync" {
  zone    = var.zone
  name    = "sync"
  type    = "A"
  records = [{ value = hcloud_server.sync.ipv4_address }]
}
