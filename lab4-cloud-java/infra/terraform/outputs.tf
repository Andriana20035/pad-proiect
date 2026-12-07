output "gateway_url" {
  description = "Adresa publica a aplicatiei (HTTPS: nginx -> smart proxy)."
  value       = var.enable_vms ? "https://${azurerm_public_ip.edge[0].fqdn}" : null
}

output "gateway_fqdn" {
  value = var.enable_vms ? azurerm_public_ip.edge[0].fqdn : null
}

output "edge_public_ip" {
  value = var.enable_vms ? azurerm_public_ip.edge[0].ip_address : null
}

output "data_private_ip" {
  value = local.data_private_ip
}

output "resource_group" {
  value = azurerm_resource_group.lab4.name
}

output "edge_vm_name" {
  value = var.enable_vms ? azurerm_linux_virtual_machine.edge[0].name : null
}

output "data_vm_name" {
  value = var.enable_vms ? azurerm_linux_virtual_machine.data[0].name : null
}

output "tls_mode" {
  value = var.tls_mode
}

output "ssh_edge" {
  description = "Doar daca allowed_ssh_cidr este setat."
  value       = var.enable_vms && var.allowed_ssh_cidr != "" ? "ssh ${var.admin_username}@${azurerm_public_ip.edge[0].ip_address}" : "SSH dezactivat (allowed_ssh_cidr gol); folositi az vm run-command"
}

output "ssh_data_via_edge" {
  description = "VM-ul data se acceseaza doar prin edge (jump host)."
  value       = var.enable_vms && var.allowed_ssh_cidr != "" ? "ssh -J ${var.admin_username}@${azurerm_public_ip.edge[0].ip_address} ${var.admin_username}@${local.data_private_ip}" : "SSH dezactivat"
}

output "app_service_url" {
  description = "Adresa publica a sistemului pe Azure App Service (HTTPS gestionat de Azure)."
  value       = var.enable_app_service ? "https://${azurerm_linux_web_app.svc["proxy"].default_hostname}" : null
}

output "app_service_apps" {
  description = "Numele aplicatiilor App Service (pentru CD si comenzile de demonstratie)."
  value       = var.enable_app_service ? { for role, app in azurerm_linux_web_app.svc : role => app.name } : null
}

output "demo_commands" {
  description = "Comenzi pentru sustinere (fara SSH)."
  value = merge(
    var.enable_vms ? {
      vm_stop_dw_a  = "az vm run-command invoke -g ${azurerm_resource_group.lab4.name} -n ${var.prefix}-data --command-id RunShellScript --scripts 'cd /opt/lab4 && docker compose stop backend-a'"
      vm_start_dw_a = "az vm run-command invoke -g ${azurerm_resource_group.lab4.name} -n ${var.prefix}-data --command-id RunShellScript --scripts 'cd /opt/lab4 && docker compose start backend-a'"
      vm_containers = "az vm run-command invoke -g ${azurerm_resource_group.lab4.name} -n ${var.prefix}-data --command-id RunShellScript --scripts 'docker ps'"
    } : {},
    var.enable_app_service ? {
      app_stop_dw_a  = "az webapp stop -g ${azurerm_resource_group.lab4.name} -n ${local.webapp_names["dw-a"]}"
      app_start_dw_a = "az webapp start -g ${azurerm_resource_group.lab4.name} -n ${local.webapp_names["dw-a"]}"
      app_logs_proxy = "az webapp log tail -g ${azurerm_resource_group.lab4.name} -n ${local.webapp_names["proxy"]}"
      app_dw_public  = "curl -s -o /dev/null -w '%%{http_code}' https://${local.webapp_host["dw-a"]}/health   # 403: DW nu este public"
    } : {}
  )
}
