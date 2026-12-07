# ---------- Azure App Service (Web App for Containers) ----------
# Acelasi sistem ca pe VM-uri, dar fara masini de administrat: 4 aplicatii web pe un singur
# App Service Plan Linux, toate din ACEEASI imagine Docker (rolul vine din "app_command_line").
#
#   Internet --HTTPS--> proxy (public, TLS gestionat de Azure pe *.azurewebsites.net)
#                         |  HTTPS prin VNet integration + service endpoint Microsoft.Web
#                         v
#                     dw-a, dw-b (accept DOAR din subnet-ul aplicatiilor) --> storage (idem, /home persistent)
#
# Activare: enable_app_service = true (implicit). Costa cat timp exista planul: "terraform destroy" la final.

# webapp_names: unice global (<nume>.azurewebsites.net) = prefix + rol + 6 caractere din abonament.
# ghcr_image:   App Service cere separat registrul (https://ghcr.io) si numele imaginii (owner/lab4-app:tag).
# storage:      /home este stocarea persistenta a App Service (supravietuieste restartului si redeploy-ului).
# proxy:        fara nginx in fata, proxy-ul refuza singur /admin/* (LAB4_BLOCK_ADMIN).
locals {
  app_service_count = var.enable_app_service ? 1 : 0
  webapp_suffix     = substr(sha1(var.subscription_id), 0, 6)
  webapp_names = {
    for role in ["proxy", "dw-a", "dw-b", "storage"] : role => "${var.prefix}-${role}-${local.webapp_suffix}"
  }
  webapp_host = { for role, name in local.webapp_names : role => "${name}.azurewebsites.net" }
  ghcr_image  = trimprefix(var.image, "ghcr.io/")
  jvm_opts    = "-Xmx192m -XX:+UseSerialGC -Xss512k -XX:+ExitOnOutOfMemoryError"

  webapps = var.enable_app_service ? {
    storage = {
      args   = "storage 9020"
      port   = "9020"
      public = false
      settings = tomap({
        WEBSITES_ENABLE_APP_SERVICE_STORAGE = "true"
        LAB3_DATA_FILE                      = "/home/data/warehouse.properties"
      })
    }
    "dw-a" = {
      args   = "backend 9011 dw-a"
      port   = "9011"
      public = false
      settings = tomap({
        WEBSITES_ENABLE_APP_SERVICE_STORAGE = "false"
        LAB3_STORAGE_URL                    = "https://${local.webapp_host["storage"]}"
      })
    }
    "dw-b" = {
      args   = "backend 9012 dw-b"
      port   = "9012"
      public = false
      settings = tomap({
        WEBSITES_ENABLE_APP_SERVICE_STORAGE = "false"
        LAB3_STORAGE_URL                    = "https://${local.webapp_host["storage"]}"
      })
    }
    proxy = {
      args   = "proxy"
      port   = "18080"
      public = true
      settings = tomap({
        WEBSITES_ENABLE_APP_SERVICE_STORAGE = "false"
        LAB3_BACKENDS                       = "https://${local.webapp_host["dw-a"]},https://${local.webapp_host["dw-b"]}"
        LAB4_API_TOKEN                      = var.api_token
        LAB4_BLOCK_ADMIN                    = "true"
        LAB4_VERSION                        = local.image_tag
      })
    }
  } : {}
}

resource "azurerm_subnet" "appsvc" {
  count                = local.app_service_count
  name                 = "appsvc-integration"
  resource_group_name  = azurerm_resource_group.lab4.name
  virtual_network_name = azurerm_virtual_network.lab4.name
  address_prefixes     = ["10.10.2.0/24"]
  service_endpoints    = ["Microsoft.Web"]

  delegation {
    name = "appsvc"
    service_delegation {
      name    = "Microsoft.Web/serverFarms"
      actions = ["Microsoft.Network/virtualNetworks/subnets/action"]
    }
  }
}

resource "azurerm_service_plan" "lab4" {
  count               = local.app_service_count
  name                = "${var.prefix}-plan"
  location            = azurerm_resource_group.lab4.location
  resource_group_name = azurerm_resource_group.lab4.name
  os_type             = "Linux"
  sku_name            = var.app_service_sku
  worker_count        = 1
  tags                = local.tags
}

# vnet_route_all_enabled: tot traficul de iesire trece prin VNet, deci apelurile catre celelalte
# aplicatii vin din subnet-ul "appsvc-integration" (service endpoint Microsoft.Web) si trec de
# restrictiile de acces; dw-a, dw-b si storage refuza orice alta sursa (inclusiv Internetul).
resource "azurerm_linux_web_app" "svc" {
  for_each                                       = local.webapps
  name                                           = local.webapp_names[each.key]
  location                                       = azurerm_resource_group.lab4.location
  resource_group_name                            = azurerm_resource_group.lab4.name
  service_plan_id                                = azurerm_service_plan.lab4[0].id
  https_only                                     = true
  client_affinity_enabled                        = false
  virtual_network_subnet_id                      = azurerm_subnet.appsvc[0].id
  ftp_publish_basic_authentication_enabled       = false
  webdeploy_publish_basic_authentication_enabled = false
  tags                                           = merge(local.tags, { role = each.key })

  site_config {
    always_on                         = true
    minimum_tls_version               = "1.2"
    scm_minimum_tls_version           = "1.2"
    ftps_state                        = "Disabled"
    http2_enabled                     = true
    health_check_path                 = "/health"
    health_check_eviction_time_in_min = 5
    app_command_line                  = each.value.args
    vnet_route_all_enabled            = true
    ip_restriction_default_action     = each.value.public ? "Allow" : "Deny"
    scm_ip_restriction_default_action = "Deny"

    application_stack {
      docker_registry_url = "https://ghcr.io"
      docker_image_name   = local.ghcr_image
    }

    dynamic "ip_restriction" {
      for_each = each.value.public ? [] : [1]
      content {
        name                      = "only-from-lab4-apps"
        priority                  = 100
        action                    = "Allow"
        virtual_network_subnet_id = azurerm_subnet.appsvc[0].id
      }
    }
  }

  app_settings = merge({
    WEBSITES_PORT     = each.value.port
    HEALTH_PORT       = each.value.port
    LAB3_BIND_HOST    = "0.0.0.0"
    JAVA_TOOL_OPTIONS = local.jvm_opts
  }, each.value.settings)

  logs {
    detailed_error_messages = false
    failed_request_tracing  = false
    http_logs {
      file_system {
        retention_in_days = 3
        retention_in_mb   = 35
      }
    }
  }

  # CD schimba imaginea (tag = SHA) si LAB4_VERSION; Terraform nu le readuce la valoarea initiala.
  lifecycle {
    ignore_changes = [
      site_config[0].application_stack[0].docker_image_name,
      app_settings["LAB4_VERSION"],
    ]
  }
}
