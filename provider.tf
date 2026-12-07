# Auth is taken from the environment. Azure credentials are ALREADY provided as:
#   ARM_SUBSCRIPTION_ID, ARM_TENANT_ID, ARM_CLIENT_ID, ARM_CLIENT_SECRET
# They are intentionally NOT declared as variables, NOT validated, and NOT checked.
provider "azurerm" {
  features {}
}
