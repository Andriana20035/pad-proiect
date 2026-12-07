terraform {
  required_version = ">= 1.6"
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.20"
    }
  }

  # Starea se pastreaza intr-un Storage Account Azure (resource group separat, care
  # supravietuieste "terraform destroy"). Valorile vin din backend.hcl, generat de
  # scripts/azure/bootstrap.sh:
  #   terraform init -backend-config=backend.hcl
  # Pentru o verificare locala fara Azure: terraform init -backend=false && terraform validate
  backend "azurerm" {}
}

provider "azurerm" {
  features {}
  subscription_id = var.subscription_id
  # Nu inregistra automat zeci de servicii Azure (pe un abonament nou dureaza foarte mult).
  # Cele folosite (Compute, Network, Storage, Web, ManagedIdentity) se inregistreaza o data:
  #   az provider register -n Microsoft.Compute --wait  (vezi docs/DEPLOY_AZURE.md)
  resource_provider_registrations = "none"
}
