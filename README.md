# azure-terraform-backend

![Terraform](https://img.shields.io/badge/Terraform-%3E%3D1.6-7B42BC?logo=terraform)
![Azure](https://img.shields.io/badge/Azure-Storage-0078D4?logo=microsoftazure)
![CI](https://github.com/Vanloukdom/azure-terraform-backend/actions/workflows/terraform-ci.yml/badge.svg)

Ce projet crée, **en Terraform**, le stockage distant des *states* Terraform sur Azure. Les state locks sont pris automatiquement. Il est déployé **une seule fois**, puis **appelé** par les autres projets, comme [`azure-databricks-unity-catalog-lab`](https://github.com/Vanloukdom/azure-databricks-unity-catalog-lab).

---

## Sommaire

1. [Pourquoi un backend distant ?](#1-pourquoi-un-backend-distant-)
2. [Ce que crée ce projet](#2-ce-que-crée-ce-projet)
3. [Prérequis](#3-prérequis)
4. [Déploiement pas à pas](#4-déploiement-pas-à-pas)
5. [Utiliser le backend dans un projet](#5-utiliser-le-backend-dans-un-projet)
6. [Tester le verrouillage](#6-tester-le-verrouillage)
7. [Restaurer un state](#7-restaurer-un-state)
8. [Ajouter un nouveau projet](#8-ajouter-un-nouveau-projet)
9. [Supprimer le backend](#9-supprimer-le-backend)
10. [Dépannage](#10-dépannage)
11. [Équivalent AWS](#11-équivalent-aws)

---

## 1. Pourquoi un backend distant ?

Par défaut, Terraform écrit l'état de l'infrastructure dans un fichier local `terraform.tfstate`. Cela pose quatre problèmes :

| Problème du state local | Ce que fait ce backend |
|---|---|
| Perdu si le poste tombe en panne | Stocké dans Azure, avec **versioning** et **corbeille** |
| Impossible à partager (collègue, CI/CD) | Accessible à toute identité qui a le rôle adéquat |
| Deux `apply` simultanés corrompent le state | **Verrou automatique** pendant chaque `plan`/`apply` |
| Données sensibles en clair sur le disque | Chiffré au repos, accès contrôlé par Entra ID |

### Deux « verrous » à ne pas confondre

| | Verrou du state | `.terraform.lock.hcl` |
|---|---|---|
| Rôle | Empêche deux exécutions simultanées sur le même state | Fige les versions exactes des providers |
| Où ? | Dans Azure : un **lease** (bail) posé sur le blob du state | Fichier dans chaque projet, **versionné dans Git** |
| Géré par | Le backend `azurerm`, automatiquement | `terraform init` / `terraform providers lock` |

Avec le backend `azurerm`, **le verrou du state ne demande aucune ressource supplémentaire**. Pas de table comme DynamoDB sur AWS : Azure Blob Storage sait poser un bail exclusif sur un fichier.

---

## 2. Ce que crée ce projet

```mermaid
flowchart TB
    subgraph RG["rg-tfstate (verrou CanNotDelete)"]
        SA["Compte de stockage sttfstateXXXXXXXX<br/>TLS 1.2 · HTTPS · aucun accès public<br/>versioning · corbeille 7 jours"]
        SA --> C["Conteneur tfstate"]
        C --> F1["01-azure-infra.tfstate"]
        C --> F2["02-databricks-uc.tfstate"]
        C --> F3["azure-terraform-backend.tfstate"]
    end
    U["Vous (Entra ID)"] -- "Storage Blob Data Contributor" --> SA
```

| Ressource | Fichier | Rôle |
|---|---|---|
| `random_string.suffix` | `main.tf` | Suffixe pour un nom de compte unique dans Azure |
| `azurerm_resource_group.tfstate` | `main.tf` | Groupe **dédié** : détruire un projet ne touche jamais à son state |
| `azurerm_storage_account.tfstate` | `main.tf` | Stockage durci, **versioning**, **corbeille**, `prevent_destroy` |
| `azurerm_storage_container.tfstate` | `main.tf` | Conteneur privé des fichiers de state |
| `azurerm_role_assignment` | `main.tf` | Vous donne accès aux données **sans clé de compte** |
| `azurerm_management_lock.tfstate` | `main.tf` | Empêche la suppression du groupe, même depuis le portail |
| `local_file` ×4 | `generated_files.tf` | Génère les fichiers `backend.hcl` à copier dans les projets |

---

## 3. Prérequis

| Outil | Vérification |
|---|---|
| Terraform ≥ 1.6 | `terraform version` |
| Azure CLI | `az version` |
| Rôle **Owner** sur l'abonnement (ou Contributor + User Access Administrator) | Requis pour l'attribution de rôle et le verrou |

---

## 4. Déploiement pas à pas

### Étape 1 — Se connecter à Azure

```bash
az login
az account show -o table                      # vérifier l'abonnement
az provider register --namespace Microsoft.Storage --wait
```

### Étape 2 — Cloner et configurer

```bash
git clone https://github.com/Vanloukdom/azure-terraform-backend.git
cd azure-terraform-backend
cp terraform.tfvars.example terraform.tfvars
```

Renseignez l'ID d'abonnement dans `terraform.tfvars` :

```bash
az account show --query id -o tsv
```

### Étape 3 — Créer le backend (state local pour ce premier passage)

```bash
terraform init
terraform fmt
terraform validate
terraform plan -out=backend.tfplan
```

Le plan doit annoncer **10 ressources à créer** : le suffixe, le groupe, le compte, le conteneur, le rôle, le verrou et 4 fichiers générés.

```bash
terraform apply backend.tfplan
```

⏱️ Environ 1 minute. Les fichiers générés apparaissent dans `generated/` :

```
generated/
├── 01-azure-infra.backend.hcl
├── 02-databricks-uc.backend.hcl
├── backend-self.hcl
└── tfstate.auto.tfvars
```

### Étape 4 — Vérifier dans Azure

```bash
terraform output
az storage account show -n "$(terraform output -raw storage_account_name)" \
  -g rg-tfstate --query "{tls:minimumTlsVersion, https:enableHttpsTrafficOnly, public:allowBlobPublicAccess}" -o table
az lock list -g rg-tfstate -o table
```

### Étape 5 — Migrer le state de ce projet dans Azure

Pour l'instant, ce projet garde son propre state **en local**. On le déplace dans le stockage qu'il vient de créer : ainsi, même le backend est protégé.

⏳ Attendez **1 à 2 minutes** que le rôle `Storage Blob Data Contributor` se propage.

1. Dans `versions.tf`, **décommentez** la ligne `backend "azurerm" {}`.
2. Lancez la migration :

```bash
terraform init -backend-config=generated/backend-self.hcl -migrate-state
```

Répondez `yes` à la question *« Do you want to copy existing state to the new backend? »*.

3. Vérifiez que le state est dans Azure, puis supprimez la copie locale :

```bash
az storage blob list --account-name "$(terraform output -raw storage_account_name)" \
  -c tfstate --auth-mode login -o table
rm -f terraform.tfstate terraform.tfstate.backup
```

4. Vérifiez que tout est cohérent : `terraform plan` doit afficher **No changes**.

### Étape 6 — Versionner

```bash
terraform providers lock -platform=linux_amd64 -platform=windows_amd64 -platform=darwin_arm64
git add .
git status        # generated/, *.tfvars et *.tfstate ne doivent PAS apparaître
git commit -m "feat: backend Terraform distant sur Azure Storage"
git push
```

---

## 5. Utiliser le backend dans un projet

Exemple avec `azure-databricks-unity-catalog-lab`.

### 1. Déclarer un backend partiel dans le projet

Dans le `versions.tf` de chaque couche (c'est déjà fait dans le lab) :

```hcl
terraform {
  backend "azurerm" {}
}
```

Le bloc reste **vide** : les valeurs sont injectées à l'initialisation. Le même code fonctionne ainsi pour n'importe quel compte Azure, et aucun nom de ressource n'est figé dans Git.

### 2. Copier les fichiers générés

```bash
BACKEND=~/chemin/vers/azure-terraform-backend/generated
LAB=~/chemin/vers/azure-databricks-unity-catalog-lab/terraform

cp "$BACKEND/01-azure-infra.backend.hcl"   "$LAB/01-azure-infra/backend.hcl"
cp "$BACKEND/02-databricks-uc.backend.hcl" "$LAB/02-databricks-uc/backend.hcl"
cp "$BACKEND/tfstate.auto.tfvars"          "$LAB/02-databricks-uc/tfstate.auto.tfvars"
```

Ces fichiers sont déjà ignorés par le `.gitignore` du lab.

### 3. Initialiser chaque couche

```bash
cd "$LAB/01-azure-infra"
terraform init -backend-config=backend.hcl
```

Le message `Successfully configured the backend "azurerm"!` confirme la connexion. Si la couche avait déjà un state local, ajoutez `-migrate-state`.

### Variante sans fichier

Pour un projet simple, on peut écrire le bloc complet directement. `terraform output backend_block_example` l'affiche prêt à copier :

```hcl
terraform {
  backend "azurerm" {
    resource_group_name  = "rg-tfstate"
    storage_account_name = "sttfstateXXXXXXXX"
    container_name       = "tfstate"
    key                  = "mon-projet/infra.tfstate"
    use_azuread_auth     = true
  }
}
```

---

## 6. Tester le verrouillage

1. Ouvrez **deux terminaux** dans une couche qui utilise le backend.
2. Terminal 1 : `terraform apply`, sans répondre à la confirmation.
3. Terminal 2 : `terraform plan`. Résultat attendu :

```
Error: Error acquiring the state lock
Lock Info:
  ID:        8f2c...
  Operation: OperationTypeApply
  Who:       van@MACHINE
```

4. Pendant ce temps, le blob est sous bail :

```bash
az storage blob show --account-name <sttfstateXXXXXXXX> -c tfstate \
  -n 01-azure-infra.tfstate --auth-mode login --query properties.lease -o table
# state = leased, status = locked
```

5. Répondez `no` dans le terminal 1 : le verrou est libéré.

**Verrou resté bloqué** après une interruption (Ctrl+C, coupure réseau) ? Après avoir vérifié que plus personne n'exécute Terraform :

```bash
terraform force-unlock <ID>
```

---

## 7. Restaurer un state

Grâce au versioning, chaque `apply` conserve la version précédente du state.

```bash
# Lister les versions d'un state
az storage blob list --account-name <sttfstateXXXXXXXX> -c tfstate \
  --prefix 01-azure-infra.tfstate --include v --auth-mode login \
  --query "[].{version:versionId, date:properties.lastModified, actuelle:isCurrentVersion}" -o table

# Télécharger une ancienne version
az storage blob download --account-name <sttfstateXXXXXXXX> -c tfstate \
  -n 01-azure-infra.tfstate --version-id "<versionId>" \
  -f state-restaure.tfstate --auth-mode login
```

Ensuite, examinez le fichier, puis poussez-le avec `terraform state push state-restaure.tfstate` depuis la couche concernée. **À faire avec précaution, et jamais pendant une exécution.**

Un state **supprimé** par erreur reste récupérable pendant 7 jours dans la corbeille (portail → compte de stockage → conteneur → *Afficher les blobs supprimés*).

---

## 8. Ajouter un nouveau projet

1. Ajoutez une entrée dans `terraform.tfvars`, en préfixant la clé par le nom du projet :

```hcl
state_keys = {
  "01-azure-infra"   = "01-azure-infra.tfstate"
  "02-databricks-uc" = "02-databricks-uc.tfstate"
  "aks-lab-infra"    = "aks-lab/infra.tfstate"
}
```

2. `terraform apply` : seul le nouveau fichier `generated/aks-lab-infra.backend.hcl` est créé.
3. Copiez-le dans le nouveau projet sous le nom `backend.hcl`.

Tous les projets partagent le même compte et le même conteneur. Chacun a **sa propre clé**, donc son propre fichier et son propre verrou.

---

## 9. Supprimer le backend

⚠️ **Supprimer le backend fait perdre les states de TOUS les projets.** Détruisez d'abord les projets qui l'utilisent (`terraform destroy` dans chacun).

Le stockage est protégé deux fois, il faut donc lever les deux protections :

```bash
# 1. Rapatrier le state de ce projet en local
#    (commenter de nouveau backend "azurerm" {} dans versions.tf)
terraform init -migrate-state

# 2. Retirer le bloc lifecycle { prevent_destroy = true } dans main.tf

# 3. Détruire (Terraform supprime le verrou Azure avant le groupe)
terraform destroy
```

---

## 10. Dépannage

| Symptôme | Cause | Solution |
|---|---|---|
| `AuthorizationFailed` sur `azurerm_role_assignment` ou `azurerm_management_lock` | Il faut **Owner** (ou User Access Administrator) | Vérifier vos rôles : `az role assignment list --assignee <votre-email> -o table` |
| `MissingSubscriptionRegistration` | Fournisseur `Microsoft.Storage` non enregistré | `az provider register --namespace Microsoft.Storage --wait` |
| `-migrate-state` : `403 AuthorizationPermissionMismatch` | Le rôle n'est pas encore propagé | Attendre 2 à 5 minutes et relancer |
| `Instance cannot be destroyed` (`prevent_destroy`) | Protection volontaire | Voir section 9 |
| `ScopeLocked` | Verrou Azure `CanNotDelete` | Passer par `terraform destroy` (section 9) ou `az lock delete --name lock-tfstate -g rg-tfstate` |
| `Error acquiring the state lock` | Une autre exécution est en cours, ou un verrou est resté bloqué | Attendre, sinon `terraform force-unlock <ID>` |
| `generated/` vide ou absent | `apply` non exécuté | `terraform apply` |

---

## 11. Équivalent AWS

| Azure (ce projet) | AWS |
|---|---|
| Compte de stockage + conteneur | Bucket S3 |
| Verrou par **bail sur le blob** | Table DynamoDB, ou **`use_lockfile = true`** (verrou natif S3, Terraform ≥ 1.10) |
| `use_azuread_auth = true` | Accès par rôle IAM |
| Versioning + corbeille | Versioning S3 + règles de cycle de vie |
| Verrou `CanNotDelete` | Politique de bucket refusant `s3:DeleteBucket` + MFA Delete |
| `prevent_destroy` | `prevent_destroy` (identique, c'est du Terraform) |

---

## Auteur

**Van Sorel Loukdom** — Ingénieur DevOps / Cloud & Data · [@Vanloukdom](https://github.com/Vanloukdom)
