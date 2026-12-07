# Default: local state (simplest for testing).
terraform {
  backend "local" {
    path = "terraform.tfstate"
  }
}

# Optional remote state. To use, create a storage account + container separately,
# then replace the block above with:
#
# terraform {
#   backend "azurerm" {
#     resource_group_name  = "rg-terraform-state"
#     storage_account_name = "tfstateagentgate"
#     container_name       = "tfstate"
#     key                  = "agentgate.terraform.tfstate"
#   }
# }
#
# Remote backend auth uses the same already-set ARM_* environment variables.
