output "public_ip" {
  description = "The agent box's stable public address: SSH to it, and the console is on it."
  value       = aws_eip.agent.public_ip
}
