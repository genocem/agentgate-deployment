variable "name" { type = string }
variable "plan_name" { type = string }
variable "resource_group_name" { type = string }
variable "location" { type = string }
variable "app_service_sku" { type = string }

variable "acr_login_server" { type = string }
variable "acr_admin_username" { type = string }

variable "acr_admin_password" {
  type      = string
  sensitive = true
}

# Image name + tag within the registry, e.g. agentgate-auth-server:latest
variable "docker_image_name" { type = string }

variable "admin_password" {
  type      = string
  sensitive = true
}

variable "approver_password" {
  type      = string
  sensitive = true
}
