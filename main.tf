#############################################
# Identité qui exécute Terraform (vous, via az login)
#############################################

data "azurerm_client_config" "current" {}

#############################################
# Nom unique du compte de stockage
# (3-24 caractères, minuscules et chiffres, unique dans tout Azure)
#############################################

resource "random_string" "suffix" {
  length  = 8
  upper   = false
  special = false
}

#############################################
# Groupe de ressources dédié aux states
# Séparé des projets : détruire un projet ne touche jamais à son state.
#############################################

resource "azurerm_resource_group" "tfstate" {
  name     = var.resource_group_name
  location = var.location
  tags     = var.tags
}

#############################################
# Compte de stockage des states
#############################################

resource "azurerm_storage_account" "tfstate" {
  name                     = "sttfstate${random_string.suffix.result}"
  resource_group_name      = azurerm_resource_group.tfstate.name
  location                 = azurerm_resource_group.tfstate.location
  account_kind             = "StorageV2"
  account_tier             = "Standard"
  account_replication_type = "LRS"

  # Durcissement
  min_tls_version                 = "TLS1_2"
  https_traffic_only_enabled      = true
  allow_nested_items_to_be_public = false

  blob_properties {
    # Chaque écriture du state conserve la version précédente :
    # un state corrompu se restaure en quelques clics.
    versioning_enabled = true

    # Un state supprimé par erreur reste récupérable N jours
    delete_retention_policy {
      days = var.soft_delete_retention_days
    }

    # Idem pour un conteneur supprimé par erreur
    container_delete_retention_policy {
      days = var.soft_delete_retention_days
    }
  }

  tags = var.tags

  # Garde-fou : "terraform destroy" échoue volontairement sur cette ressource.
  # Pour vraiment supprimer le stockage : retirer ce bloc, puis destroy.
  lifecycle {
    prevent_destroy = true
  }
}

#############################################
# Conteneur des states
# storage_account_id => création via l'API Azure Resource Manager :
# aucun droit "data plane" nécessaire, aucune attente de propagation RBAC.
#############################################

resource "azurerm_storage_container" "tfstate" {
  name                  = var.container_name
  storage_account_id    = azurerm_storage_account.tfstate.id
  container_access_type = "private"
}

#############################################
# Accès aux données par Entra ID
# Les projets utiliseront use_azuread_auth = true : aucune clé de compte
# n'est jamais manipulée ni stockée.
#############################################

resource "azurerm_role_assignment" "current_user_blob_contributor" {
  scope                = azurerm_storage_account.tfstate.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = data.azurerm_client_config.current.object_id
}

#############################################
# Verrou Azure : empêche toute suppression accidentelle du groupe
# (portail, CLI, autre projet Terraform...)
#############################################

resource "azurerm_management_lock" "tfstate" {
  name       = "lock-tfstate"
  scope      = azurerm_resource_group.tfstate.id
  lock_level = "CanNotDelete"
  notes      = "Contient les states Terraform - ne pas supprimer"
}
