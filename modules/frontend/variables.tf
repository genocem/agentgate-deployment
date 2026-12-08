variable "name" { type = string }
variable "resource_group_name" { type = string }
variable "location" { type = string }

# Share the auth server's App Service plan (no extra plan cost).
variable "service_plan_id" { type = string }

variable "acr_login_server" { type = string }
variable "acr_admin_username" { type = string }

variable "acr_admin_password" {
  type      = string
  sensitive = true
}

# Image name + tag within the registry, e.g. agentgate-frontend:latest
variable "docker_image_name" { type = string }

# Public base URL of the auth server, e.g. https://agentgate-auth-dev.azurewebsites.net
variable "auth_server_url" { type = string }
