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
  description = "Adresa ta IP publica in format CIDR, de ex. 89.28.10.20/32. Doar ea poate face SSH pe VM-ul edge."
  type        = string
}

variable "image" {
  description = "Imaginea Docker publicata de CI, de ex. ghcr.io/numele-tau/lab4-app:latest"
  type        = string
}

variable "api_token" {
  description = "Tokenul cerut de gateway pentru /api/* (gol = fara autentificare)."
  type        = string
  default     = ""
  sensitive   = true
}

variable "allow_ssh_from_github_actions" {
  description = "Permite SSH (doar cu cheie) din orice IP, necesar pentru job-ul de deploy din GitHub Actions."
  type        = bool
  default     = true
}
