resource "azurerm_service_plan" "this" {
  name                = var.plan_name
  resource_group_name = var.resource_group_name
  location            = var.location
  os_type             = "Linux"
  sku_name            = var.app_service_sku
}

resource "azurerm_linux_web_app" "this" {
  name                = var.name
  resource_group_name = var.resource_group_name
  location            = var.location
  service_plan_id     = azurerm_service_plan.this.id

  https_only = true

  app_settings = {
    # Route App Service traffic to the Spring Boot port.
    WEBSITES_PORT               = "9000"
    AGENTGATE_ADMIN_PASSWORD    = var.admin_password
    AGENTGATE_APPROVER_PASSWORD = var.approver_password
  }

  site_config {
    always_on = true

    application_stack {
      # Prebuilt image (built from agentgate-auth-server/Dockerfile, pushed to ACR).
      docker_image_name        = var.docker_image_name
      docker_registry_url      = "https://${var.acr_login_server}"
      docker_registry_username = var.acr_admin_username
      docker_registry_password = var.acr_admin_password
    }
  }
}
