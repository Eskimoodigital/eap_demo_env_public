output "vpc_id" {
  description = "This VPC's id."
  value       = aws_vpc.this.id
}

output "vpc_cidr" {
  description = "This VPC's block. A target's security group admits its service port from the agent VPC's, which has no route to it."
  value       = aws_vpc.this.cidr_block
}

output "workload_subnet_id" {
  description = "The subnet the instance in this VPC launches into."
  value       = aws_subnet.workload.id
}

output "workload_subnet_cidr" {
  description = "The workload subnet's block. The root module pins each target's private address out of this, so every address is known before any instance boots."
  value       = aws_subnet.workload.cidr_block
}

output "sensor_subnet_id" {
  description = "The empty subnet, with its own route table and no default route, for the product to place a sensor in. Nothing in this configuration launches anything into it."
  value       = aws_subnet.sensor.id
}
