variable "name" {
  description = "This target's name. It is what the listener puts in its own reply, so two targets can never be confused."
  type        = string
}

variable "port" {
  description = "The one port this target answers on."
  type        = number
}

variable "vpc_id" {
  description = "The VPC this target lives in."
  type        = string
}

variable "subnet_id" {
  description = "The workload subnet to launch into. Never a sensor subnet."
  type        = string
}

variable "private_ip" {
  description = "The address to pin this target to. Pinned by the root module so that every target's address is known before any instance boots, which is what lets the agent box's brief be rendered in one pass."
  type        = string
}

variable "agent_vpc_cidr" {
  description = "The agent VPC's block, and the only source this target's service port is admitted from. There is no route from that VPC to this one, so the security group is not what stands in the way."
  type        = string
}

variable "key_name" {
  description = "An existing EC2 key pair. A target has no public address, so this is only usable through a path the product grants."
  type        = string
}

variable "instance_type" {
  description = "Instance type for a target. arm64, because the listener is stdlib Python and indifferent to the architecture."
  type        = string
  default     = "t4g.nano"
}
