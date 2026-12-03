# Doua instante virtuale (intre 2 si M, conform cerintei):
#   edge : IP public, nginx (reverse proxy) + smart proxy-ul din Lab 3
#   data : fara acces din Internet, storage + DW A + DW B
locals {
  edge_private_ip = "10.10.1.4"
  data_private_ip = "10.10.1.5"
  ssh_public_key  = file(pathexpand(var.ssh_public_key_path))
  tags            = { project = "pad-lab4" }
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
    name                       = "http-from-internet"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "80"
    source_address_prefix      = "Internet"
    destination_address_prefix = "*"
  }

  security_rule {
    name                       = "ssh-from-my-ip"
    priority                   = 110
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "22"
    source_address_prefix      = var.allowed_ssh_cidr
    destination_address_prefix = "*"
  }

  # SSH din GitHub Actions pentru CD. Runner-ele GitHub nu au IP fix, de aceea regula
  # permite orice IP; autentificarea se face DOAR cu cheie SSH (parolele sunt dezactivate).
  dynamic "security_rule" {
    for_each = var.allow_ssh_from_github_actions ? [1] : []
    content {
      name                       = "ssh-for-cd"
      priority                   = 120
      direction                  = "Inbound"
      access                     = "Allow"
      protocol                   = "Tcp"
      source_port_range          = "*"
      destination_port_range     = "22"
      source_address_prefix      = "Internet"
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
  name                = "${var.prefix}-edge-ip"
  location            = azurerm_resource_group.lab4.location
  resource_group_name = azurerm_resource_group.lab4.name
  allocation_method   = "Static"
  sku                 = "Standard"
  tags                = local.tags
}

# VM-ul data are nevoie de iesire in Internet ca sa descarce imaginea Docker.
# Intrarea din Internet este blocata de NSG-ul "data"; IP-ul serveste doar traficului de iesire.
resource "azurerm_public_ip" "data_egress" {
  name                = "${var.prefix}-data-egress-ip"
  location            = azurerm_resource_group.lab4.location
  resource_group_name = azurerm_resource_group.lab4.name
  allocation_method   = "Static"
  sku                 = "Standard"
  tags                = local.tags
}

# ---------- Placi de retea ----------
resource "azurerm_network_interface" "edge" {
  name                = "${var.prefix}-edge-nic"
  location            = azurerm_resource_group.lab4.location
  resource_group_name = azurerm_resource_group.lab4.name
  tags                = local.tags

  ip_configuration {
    name                          = "primary"
    subnet_id                     = azurerm_subnet.app.id
    private_ip_address_allocation = "Static"
    private_ip_address            = local.edge_private_ip
    public_ip_address_id          = azurerm_public_ip.edge.id
  }
}

resource "azurerm_network_interface" "data" {
  name                = "${var.prefix}-data-nic"
  location            = azurerm_resource_group.lab4.location
  resource_group_name = azurerm_resource_group.lab4.name
  tags                = local.tags

  ip_configuration {
    name                          = "primary"
    subnet_id                     = azurerm_subnet.app.id
    private_ip_address_allocation = "Static"
    private_ip_address            = local.data_private_ip
    public_ip_address_id          = azurerm_public_ip.data_egress.id
  }
}

resource "azurerm_network_interface_security_group_association" "edge" {
  network_interface_id      = azurerm_network_interface.edge.id
  network_security_group_id = azurerm_network_security_group.edge.id
}

resource "azurerm_network_interface_security_group_association" "data" {
  network_interface_id      = azurerm_network_interface.data.id
  network_security_group_id = azurerm_network_security_group.data.id
}

# ---------- Masini virtuale (configurate automat prin cloud-init) ----------
resource "azurerm_linux_virtual_machine" "data" {
  name                  = "${var.prefix}-data"
  location              = azurerm_resource_group.lab4.location
  resource_group_name   = azurerm_resource_group.lab4.name
  size                  = var.vm_size
  admin_username        = var.admin_username
  network_interface_ids = [azurerm_network_interface.data.id]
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
  }))
}

resource "azurerm_linux_virtual_machine" "edge" {
  name                  = "${var.prefix}-edge"
  location              = azurerm_resource_group.lab4.location
  resource_group_name   = azurerm_resource_group.lab4.name
  size                  = var.vm_size
  admin_username        = var.admin_username
  network_interface_ids = [azurerm_network_interface.edge.id]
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
    image          = var.image
    data_host      = local.data_private_ip
    api_token      = var.api_token
  }))

  depends_on = [azurerm_linux_virtual_machine.data]
}
