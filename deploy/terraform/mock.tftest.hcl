mock_provider "hcloud" {}
run "private_demo" {
  command = plan
  variables {
    zone       = "example.invalid"
    admin_cidr = "192.0.2.17/32"
    ssh_key_id = 1234
    revision   = "0123456789abcdef0123456789abcdef01234567"
  }
  assert {
    condition     = length(hcloud_firewall.private.rule) == 1 && length(hcloud_server.sync.firewall_ids) == 1
    error_message = "Expect one restricted rule and an attached firewall."
  }
}
