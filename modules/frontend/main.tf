resource "azurerm_linux_web_app" "this" {
  name                = var.name
  resource_group_name = var.resource_group_name
  location            = var.location
  service_plan_id     = var.service_plan_id

  https_only = true

  app_settings = {
    # nginx inside the container listens on port 80.
    WEBSITES_PORT   = "80"
    AUTH_SERVER_URL = var.auth_server_url
  }

  site_config {
    always_on = true

    application_stack {
      docker_image_name        = var.docker_image_name
      docker_registry_url      = "https://${var.acr_login_server}"
      docker_registry_username = var.acr_admin_username
      docker_registry_password = var.acr_admin_password
    }
  }
}
