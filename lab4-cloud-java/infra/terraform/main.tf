# Doua instante virtuale (intre 2 si M, conform cerintei):
#   edge : IP public, nginx (reverse proxy) + smart proxy-ul din Lab 3
#   data : fara acces din Internet, storage + DW A + DW B
# dns_label: eticheta DNS a IP-ului public -> <eticheta>.<regiune>.cloudapp.azure.com (necesara pentru
#            Let's Encrypt). Implicit: prefix + 6 caractere derivate din abonament (unica, stabila la fiecare apply).
# image_tag: versiunea afisata de /health (tag-ul imaginii, ex. "latest" sau SHA-ul commit-ului).
locals {
  edge_private_ip = "10.10.1.4"
  data_private_ip = "10.10.1.5"
  ssh_public_key  = file(pathexpand(var.ssh_public_key_path))
  tags            = { project = "pad-lab4" }
  dns_label       = var.dns_label != "" ? var.dns_label : "${var.prefix}-${substr(sha1(var.subscription_id), 0, 6)}"
  image_tag       = try(regex(":([^:/]+)$", var.image)[0], "latest")
  vm_count        = var.enable_vms ? 1 : 0
}

resource "azurerm_resource_group" "lab4" {
  name     = "${var.prefix}-rg"
  location = var.location
  tags     = local.tags
}

resource "azurerm_virtual_network" "lab4" {
  name                = "${var.prefix}-vnet"
  address_space       = ["10.10.0.0/16"]
  location            = azurerm_resource_group.lab4.location
  resource_group_name = azurerm_resource_group.lab4.name
  tags                = local.tags
}

resource "azurerm_subnet" "app" {
  name                 = "app"
  resource_group_name  = azurerm_resource_group.lab4.name
  virtual_network_name = azurerm_virtual_network.lab4.name
  address_prefixes     = ["10.10.1.0/24"]
}

# ---------- Reguli de retea ----------
resource "azurerm_network_security_group" "edge" {
  name                = "${var.prefix}-edge-nsg"
  location            = azurerm_resource_group.lab4.location
  resource_group_name = azurerm_resource_group.lab4.name
  tags                = local.tags

  security_rule {
    name                       = "http-https-from-internet"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_ranges    = ["80", "443"]
    source_address_prefix      = "Internet"
    destination_address_prefix = "*"
  }

  # SSH doar pentru administrare, doar din IP-ul tau (allowed_ssh_cidr = "" -> fara SSH deloc).
  # CD NU foloseste SSH: deploy-ul se face prin "az vm run-command" (Azure control plane, OIDC).
  dynamic "security_rule" {
    for_each = var.allowed_ssh_cidr != "" ? [1] : []
    content {
      name                       = "ssh-from-admin-ip"
      priority                   = 110
      direction                  = "Inbound"
      access                     = "Allow"
      protocol                   = "Tcp"
      source_port_range          = "*"
      destination_port_range     = "22"
      source_address_prefix      = var.allowed_ssh_cidr
      destination_address_prefix = "*"
    }
  }
}

resource "azurerm_network_security_group" "data" {
  name                = "${var.prefix}-data-nsg"
  location            = azurerm_resource_group.lab4.location
  resource_group_name = azurerm_resource_group.lab4.name
  tags                = local.tags

  security_rule {
    name                       = "dw-from-edge"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_ranges    = ["9011", "9012"]
    source_address_prefix      = local.edge_private_ip
    destination_address_prefix = "*"
  }

  security_rule {
    name                       = "ssh-from-edge"
    priority                   = 110
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "22"
    source_address_prefix      = local.edge_private_ip
    destination_address_prefix = "*"
  }

  security_rule {
    name                       = "deny-everything-else"
    priority                   = 4000
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }
}

# ---------- IP-uri publice ----------
resource "azurerm_public_ip" "edge" {
  count               = local.vm_count
  name                = "${var.prefix}-edge-ip"
  location            = azurerm_resource_group.lab4.location
  resource_group_name = azurerm_resource_group.lab4.name
  allocation_method   = "Static"
  sku                 = "Standard"
  domain_name_label   = local.dns_label
  tags                = local.tags
}

# VM-ul data are nevoie de iesire in Internet ca sa descarce imaginea Docker.
# Intrarea din Internet este blocata de NSG-ul "data"; IP-ul serveste doar traficului de iesire.
resource "azurerm_public_ip" "data_egress" {
  count               = local.vm_count
  name                = "${var.prefix}-data-egress-ip"
  location            = azurerm_resource_group.lab4.location
  resource_group_name = azurerm_resource_group.lab4.name
  allocation_method   = "Static"
  sku                 = "Standard"
  tags                = local.tags
}

# ---------- Placi de retea ----------
resource "azurerm_network_interface" "edge" {
  count               = local.vm_count
  name                = "${var.prefix}-edge-nic"
  location            = azurerm_resource_group.lab4.location
  resource_group_name = azurerm_resource_group.lab4.name
  tags                = local.tags

  ip_configuration {
    name                          = "primary"
    subnet_id                     = azurerm_subnet.app.id
    private_ip_address_allocation = "Static"
    private_ip_address            = local.edge_private_ip
    public_ip_address_id          = azurerm_public_ip.edge[0].id
  }
}

resource "azurerm_network_interface" "data" {
  count               = local.vm_count
  name                = "${var.prefix}-data-nic"
  location            = azurerm_resource_group.lab4.location
  resource_group_name = azurerm_resource_group.lab4.name
  tags                = local.tags

  ip_configuration {
    name                          = "primary"
    subnet_id                     = azurerm_subnet.app.id
    private_ip_address_allocation = "Static"
    private_ip_address            = local.data_private_ip
    public_ip_address_id          = azurerm_public_ip.data_egress[0].id
  }
}

resource "azurerm_network_interface_security_group_association" "edge" {
  count                     = local.vm_count
  network_interface_id      = azurerm_network_interface.edge[0].id
  network_security_group_id = azurerm_network_security_group.edge.id
}

resource "azurerm_network_interface_security_group_association" "data" {
  count                     = local.vm_count
  network_interface_id      = azurerm_network_interface.data[0].id
  network_security_group_id = azurerm_network_security_group.data.id
}

# ---------- Masini virtuale (configurate automat prin cloud-init) ----------
resource "azurerm_linux_virtual_machine" "data" {
  count                 = local.vm_count
  name                  = "${var.prefix}-data"
  location              = azurerm_resource_group.lab4.location
  resource_group_name   = azurerm_resource_group.lab4.name
  size                  = var.vm_size
  disk_controller_type  = var.vm_disk_controller
  admin_username        = var.admin_username
  network_interface_ids = [azurerm_network_interface.data[0].id]
  tags                  = local.tags

  admin_ssh_key {
    username   = var.admin_username
    public_key = local.ssh_public_key
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "Standard_LRS"
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server"
    version   = "latest"
  }

  custom_data = base64encode(templatefile("${path.module}/cloud-init-data.yaml.tftpl", {
    admin_username = var.admin_username
    compose_b64    = base64encode(file("${path.module}/../../deploy/data/docker-compose.yml"))
    image          = var.image
    image_tag      = local.image_tag
  }))
}

resource "azurerm_linux_virtual_machine" "edge" {
  count                 = local.vm_count
  name                  = "${var.prefix}-edge"
  location              = azurerm_resource_group.lab4.location
  resource_group_name   = azurerm_resource_group.lab4.name
  size                  = var.vm_size
  disk_controller_type  = var.vm_disk_controller
  admin_username        = var.admin_username
  network_interface_ids = [azurerm_network_interface.edge[0].id]
  tags                  = local.tags

  admin_ssh_key {
    username   = var.admin_username
    public_key = local.ssh_public_key
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "Standard_LRS"
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server"
    version   = "latest"
  }

  custom_data = base64encode(templatefile("${path.module}/cloud-init-edge.yaml.tftpl", {
    admin_username = var.admin_username
    compose_b64    = base64encode(file("${path.module}/../../deploy/edge/docker-compose.yml"))
    nginx_b64      = base64encode(file("${path.module}/../../deploy/edge/nginx.conf"))
    tls_sh_b64     = base64encode(file("${path.module}/../../deploy/edge/tls.sh"))
    image          = var.image
    image_tag      = local.image_tag
    data_host      = local.data_private_ip
    api_token      = var.api_token
    tls_domain     = azurerm_public_ip.edge[0].fqdn
    tls_mode       = var.tls_mode
    tls_email      = var.letsencrypt_email
  }))

  depends_on = [azurerm_linux_virtual_machine.data]
}

# ---------- Drepturi pentru CD (GitHub Actions prin OIDC, fara SSH) ----------
# Identitatea este creata de scripts/azure/bootstrap.sh in resource group-ul de stare
# (supravietuieste destroy/apply). Aici primeste drepturi DOAR in resource group-ul laboratorului:
#   - Virtual Machine Contributor: "az vm run-command" pe VM-uri (include runCommand/action);
#   - Website Contributor: schimbarea imaginii si a setarilor aplicatiilor App Service.
resource "azurerm_role_assignment" "github_deploy" {
  count                = var.deploy_principal_id != "" && var.enable_vms ? 1 : 0
  scope                = azurerm_resource_group.lab4.id
  role_definition_name = "Virtual Machine Contributor"
  principal_id         = var.deploy_principal_id
  principal_type       = "ServicePrincipal"
}

resource "azurerm_role_assignment" "github_deploy_webapps" {
  count                = var.deploy_principal_id != "" && var.enable_app_service ? 1 : 0
  scope                = azurerm_resource_group.lab4.id
  role_definition_name = "Website Contributor"
  principal_id         = var.deploy_principal_id
  principal_type       = "ServicePrincipal"
}
