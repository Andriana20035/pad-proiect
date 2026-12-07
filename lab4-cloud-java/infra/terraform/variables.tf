variable "subscription_id" {
  description = "ID-ul abonamentului Azure (az account show --query id -o tsv)."
  type        = string
}

variable "location" {
  description = "Regiunea Azure. Abonamentele Azure for Students permit doar unele regiuni."
  type        = string
  default     = "westeurope"
}

variable "prefix" {
  description = "Prefix pentru numele resurselor."
  type        = string
  default     = "pad-lab4"
}

variable "vm_size" {
  description = "Dimensiunea VM-urilor (B1s/B2s intra in creditele de student)."
  type        = string
  default     = "Standard_B1s"
}

variable "vm_disk_controller" {
  description = "null (implicit, SCSI) sau \"NVMe\" pentru seriile v6/v7 (ex. Standard_D2als_v6), care accepta doar NVMe."
  type        = string
  default     = null
}

variable "admin_username" {
  type    = string
  default = "azureuser"
}

variable "ssh_public_key_path" {
  description = "Cheia publica SSH folosita pentru ambele VM-uri."
  type        = string
  default     = "~/.ssh/id_ed25519.pub"
}

variable "allowed_ssh_cidr" {
  description = "IP-ul tau public in format CIDR (ex. 89.28.10.20/32): doar el poate face SSH pe edge. Gol = SSH inchis complet."
  type        = string
  default     = ""

  validation {
    condition     = var.allowed_ssh_cidr == "" || (can(cidrhost(var.allowed_ssh_cidr, 0)) && !contains(["0.0.0.0/0", "*"], var.allowed_ssh_cidr))
    error_message = "allowed_ssh_cidr trebuie sa fie un CIDR concret (ex. 89.28.10.20/32) sau gol; 0.0.0.0/0 nu este permis."
  }
}

variable "image" {
  description = "Imaginea Docker publicata de CI, de ex. ghcr.io/numele-tau/lab4-app:latest"
  type        = string

  validation {
    condition     = startswith(var.image, "ghcr.io/") && var.image == lower(var.image)
    error_message = "image trebuie sa fie in GHCR, cu litere mici: ghcr.io/<utilizator>/lab4-app:<tag>."
  }
}

variable "api_token" {
  description = "Tokenul cerut de gateway pentru /api/* (gol = fara autentificare)."
  type        = string
  default     = ""
  sensitive   = true
}

variable "dns_label" {
  description = "Eticheta DNS a IP-ului public (<eticheta>.<regiune>.cloudapp.azure.com). Gol = generata din prefix + abonament."
  type        = string
  default     = ""
}

variable "tls_mode" {
  description = "letsencrypt (certificat real), letsencrypt-staging (teste, fara limite de rata) sau selfsigned."
  type        = string
  default     = "letsencrypt"

  validation {
    condition     = contains(["letsencrypt", "letsencrypt-staging", "selfsigned"], var.tls_mode)
    error_message = "tls_mode: letsencrypt | letsencrypt-staging | selfsigned."
  }
}

variable "letsencrypt_email" {
  description = "Email pentru notificarile Let's Encrypt (optional)."
  type        = string
  default     = ""
}

variable "deploy_principal_id" {
  description = "principalId al identitatii GitHub Actions creata de scripts/azure/bootstrap.sh. Gol = fara CD."
  type        = string
  default     = ""
}

variable "enable_vms" {
  description = "Sarcina de baza (optiunea 2): sistemul pe 2 VM-uri (edge + data)."
  type        = bool
  default     = true
}

variable "enable_app_service" {
  description = "Sistemul si pe Azure App Service (4 Web App for Containers pe un plan Linux)."
  type        = bool
  default     = true
}

variable "app_service_sku" {
  description = "SKU-ul planului App Service. B1 este cel mai mic care permite VNet integration si Always On."
  type        = string
  default     = "B1"

  validation {
    condition     = !contains(["F1", "D1", "FREE", "SHARED"], upper(var.app_service_sku))
    error_message = "F1/D1 nu suporta VNet integration (necesara ca DW si storage sa nu fie publice). Folositi B1 sau mai mare."
  }
}
