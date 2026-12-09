variable "name" {
  description = "Name of this VPC, used for every Name tag inside it."
  type        = string
}

variable "cidr" {
  description = "This VPC's block, a sixteenth of the rig's base_cidr. Two subnets are carved from it, a sixteenth of it each: the workload subnet and the sensor subnet."
  type        = string
}
