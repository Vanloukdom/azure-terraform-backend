#############################################
# Génération des fichiers de configuration du backend
# Dossier generated/ (ignoré par Git) : à copier dans les projets.
#############################################

locals {
  backend_common = {
    resource_group_name  = azurerm_resource_group.tfstate.name
    storage_account_name = azurerm_storage_account.tfstate.name
    container_name       = azurerm_storage_container.tfstate.name
  }
}

# Un backend.hcl par couche déclarée dans var.state_keys
resource "local_file" "backend" {
  for_each = var.state_keys

  filename        = "${path.module}/generated/${each.key}.backend.hcl"
  file_permission = "0644"
  content         = <<-EOT
    # Généré par azure-terraform-backend - ne pas versionner
    # Utilisation : terraform init -backend-config=backend.hcl
    resource_group_name  = "${local.backend_common.resource_group_name}"
    storage_account_name = "${local.backend_common.storage_account_name}"
    container_name       = "${local.backend_common.container_name}"
    key                  = "${each.value}"
    use_azuread_auth     = true
  EOT
}

# Backend de CE projet, pour migrer son propre state dans Azure
resource "local_file" "backend_self" {
  filename        = "${path.module}/generated/backend-self.hcl"
  file_permission = "0644"
  content         = <<-EOT
    # Généré par azure-terraform-backend - ne pas versionner
    resource_group_name  = "${local.backend_common.resource_group_name}"
    storage_account_name = "${local.backend_common.storage_account_name}"
    container_name       = "${local.backend_common.container_name}"
    key                  = "azure-terraform-backend.tfstate"
    use_azuread_auth     = true
  EOT
}

# Variables lues par la couche 02 du lab Databricks (terraform_remote_state)
resource "local_file" "remote_state_tfvars" {
  filename        = "${path.module}/generated/tfstate.auto.tfvars"
  file_permission = "0644"
  content         = <<-EOT
    # Généré par azure-terraform-backend - ne pas versionner
    tfstate_resource_group_name  = "${local.backend_common.resource_group_name}"
    tfstate_storage_account_name = "${local.backend_common.storage_account_name}"
    tfstate_container_name       = "${local.backend_common.container_name}"
  EOT
}
