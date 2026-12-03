output "gateway_url" {
  description = "Adresa publica a aplicatiei (nginx -> smart proxy)."
  value       = "http://${azurerm_public_ip.edge.ip_address}"
}

output "edge_public_ip" {
  value = azurerm_public_ip.edge.ip_address
}

output "data_private_ip" {
  value = local.data_private_ip
}

output "ssh_edge" {
  value = "ssh ${var.admin_username}@${azurerm_public_ip.edge.ip_address}"
}

output "ssh_data_via_edge" {
  description = "VM-ul data se acceseaza doar prin edge (jump host)."
  value       = "ssh -J ${var.admin_username}@${azurerm_public_ip.edge.ip_address} ${var.admin_username}@${local.data_private_ip}"
}
