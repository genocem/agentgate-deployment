variable "vnet_name" { type = string }
variable "nsg_name" { type = string }
variable "subnet_name" { type = string }
variable "resource_group_name" { type = string }
variable "location" { type = string }
variable "vnet_cidr" { type = string }
variable "agent_subnet_cidr" { type = string }
variable "allow_ssh_cidrs" { type = list(string) }
