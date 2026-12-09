output "name" {
  description = "This target's name, as the listener reports it."
  value       = var.name
}

output "private_ip" {
  description = "This target's private address. The only address it has."
  value       = aws_instance.target.private_ip
}

output "port" {
  description = "The port it answers on."
  value       = var.port
}
