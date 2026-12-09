# Exactly what a customer needs next, and nothing they would have to go and
# look up. Two of these go into the product's console when authoring a grant;
# one goes into a browser.

output "agent_public_ip" {
  description = "The agent box. SSH to it as ec2-user with the key named in key_name."
  value       = module.agent.public_ip
}

output "console_url" {
  description = "The console. It has NO AUTHENTICATION: anything that can reach this URL can drive an agent with your model credential."
  value       = "http://${module.agent.public_ip}:${var.console_port}"
}

output "targets" {
  description = "Every target: the name it answers with, the private address it answers on, and its port. This is what a grant is authored from, and what /etc/signalbox/estate.env on the agent box already holds."
  value = [
    for name in sort(keys(module.target)) : {
      name       = module.target[name].name
      private_ip = module.target[name].private_ip
      port       = module.target[name].port
    }
  ]
}

output "sensor_subnets" {
  description = "The empty subnet in each VPC, with its own route table and no default route, for the product to place a sensor in. Nothing in this configuration launches anything into one, and the rig cannot be used for its purpose until they are filled."
  value = merge(
    { "signalbox-agent" = module.agent_network.sensor_subnet_id },
    { for name, net in module.target_network : "signalbox-${name}" => net.sensor_subnet_id },
  )
}
