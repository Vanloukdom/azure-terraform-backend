terraform {
  required_version = ">= 1.6.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }

  # ---------------------------------------------------------------------------
  # Problème de la poule et de l'œuf : ce projet crée le stockage des states,
  # il ne peut donc pas y stocker son propre state au premier "apply".
  #
  #   1er apply  : state LOCAL (ce bloc reste commenté)
  #   Ensuite    : décommenter le bloc, puis
  #                terraform init -backend-config=generated/backend-self.hcl -migrate-state
  # ---------------------------------------------------------------------------
  # backend "azurerm" {}
}

provider "azurerm" {
  features {}

  # Authentification : Azure CLI (az login). Obligatoire depuis azurerm 4.x.
  subscription_id = var.subscription_id
}
