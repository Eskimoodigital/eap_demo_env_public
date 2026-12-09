variable "name" {
  description = "Name for the agent box and its security group."
  type        = string
}

variable "vpc_id" {
  description = "The agent VPC."
  type        = string
}

variable "subnet_id" {
  description = "The agent VPC's workload subnet. Never a sensor subnet."
  type        = string
}

variable "admin_cidr" {
  description = "The one block allowed to reach SSH and the console. No default anywhere in this configuration: the console has no authentication."
  type        = string
}

variable "console_port" {
  description = "The port the console listens on, opened to admin_cidr only."
  type        = number
}

variable "key_name" {
  description = "An existing EC2 key pair. This module creates none and writes no private key to state."
  type        = string
}

variable "instance_type" {
  description = "Instance type for the agent box. x86_64, because that is the architecture the console has been built and tested on."
  type        = string
  default     = "t3.small"
}

variable "kit_repo_url" {
  description = "Where first boot fetches the kit from."
  type        = string
}

variable "kit_ref" {
  description = "The branch or tag to fetch."
  type        = string
}

variable "targets" {
  description = "The brief the console opens with: one entry per target, each a name, the address it answers on and its port. Rendered into one --target argument each."
  type = list(object({
    name = string
    host = string
    port = number
  }))
}
