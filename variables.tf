variable "subscription_id" {
  description = "ID de l'abonnement Azure (az account show --query id -o tsv)."
  type        = string
}

variable "location" {
  description = "Région Azure du stockage des states."
  type        = string
  default     = "francecentral"
}

variable "resource_group_name" {
  description = "Nom du groupe de ressources dédié aux states Terraform."
  type        = string
  default     = "rg-tfstate"
}

variable "container_name" {
  description = "Nom du conteneur qui reçoit les fichiers de state."
  type        = string
  default     = "tfstate"
}

variable "soft_delete_retention_days" {
  description = "Nombre de jours pendant lesquels un state supprimé reste récupérable."
  type        = number
  default     = 7

  validation {
    condition     = var.soft_delete_retention_days >= 1 && var.soft_delete_retention_days <= 365
    error_message = "La rétention doit être comprise entre 1 et 365 jours."
  }
}

variable "state_keys" {
  description = <<-EOT
    States à préparer : nom du fichier backend.hcl à générer => clé (chemin du
    fichier de state dans le conteneur). Une entrée par couche Terraform qui
    utilisera ce backend.
  EOT
  type        = map(string)
  default = {
    "01-azure-infra"   = "01-azure-infra.tfstate"
    "02-databricks-uc" = "02-databricks-uc.tfstate"
  }
}

variable "tags" {
  description = "Tags appliqués aux ressources."
  type        = map(string)
  default = {
    purpose    = "terraform-state"
    managed_by = "terraform"
    owner      = "van"
  }
}
