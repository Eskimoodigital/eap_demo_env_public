# The Signal Box demonstration rig: three VPCs with no path between them, one
# agent box, and one target in each of the other two.
#
#   terraform init
#   terraform apply -var admin_cidr=203.0.113.4/32 -var key_name=my-key
#
# This is OPTIONAL. The installers in `install/` stand alone and will build the
# same demonstration on machines a customer already has; this is for a customer
# who would rather have it built for them.
#
# THE WHOLE POINT IS THAT THE THREE VPCs ARE NOT CONNECTED. There is no peering
# connection, no transit gateway, no VPN, no Direct Connect, no PrivateLink
# endpoint, and no route from any one of them to any other. The product being
# demonstrated grants a path between two machines that have none; a route added
# here to "make the demo work" removes the thing on show, and this configuration
# is checked for one before the kit is published.
#
# So after `terraform apply` every dial from the agent box to a target FAILS,
# and that is the expected state of a healthy rig. It starts working when a
# sensor is in each sensor subnet and a grant has been authored, both from the
# product's console - which is the demonstration.
#
# WHAT IT DOES NOT BUILD, deliberately: no key pair (`key_name` names one of
# yours, and no private key is ever written to terraform state), no NAT gateway,
# no load balancer and no sensor. The sensor subnets are left empty for the
# product to fill.

terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = merge({
      Project   = "signalbox"
      ManagedBy = "terraform"
    }, var.tags)
  }
}

locals {
  # A sixteenth of base_cidr per VPC - a /20 at the default /16 - with the agent
  # taking the first and each target the next. Written once, here, so that the
  # deploy and the outputs cannot disagree about which block is whose.
  agent_vpc_cidr   = cidrsubnet(var.base_cidr, 4, 0)
  target_vpc_cidrs = { for i, t in var.targets : t.name => cidrsubnet(var.base_cidr, 4, i + 1) }

  # EVERY TARGET'S ADDRESS IS PINNED, AND KNOWN BEFORE ANY INSTANCE BOOTS. The
  # agent box's brief has to name every target's address in its own user-data,
  # which is rendered before anything launches; an address AWS chose at launch
  # would not exist yet. The tenth address of each workload subnet, derived from
  # the module's own output so the arithmetic lives in one place.
  target_private_ips = {
    for name, net in module.target_network : name => cidrhost(net.workload_subnet_cidr, 10)
  }

  # The brief, in the shape install/agent-box.sh's --target name:host:port takes.
  target_brief = [
    for t in var.targets : {
      name = t.name
      host = local.target_private_ips[t.name]
      port = t.port
    }
  ]
}

# --- the three networks -------------------------------------------------------
#
# All of them from one module, which is what makes "every VPC has an empty
# sensor subnet with no default route" a property of the configuration rather
# than of three copies that have to be kept in step.

module "agent_network" {
  source = "./modules/network"

  name = "signalbox-agent"
  cidr = local.agent_vpc_cidr
}

module "target_network" {
  source   = "./modules/network"
  for_each = local.target_vpc_cidrs

  name = "signalbox-${each.key}"
  cidr = each.value
}

# --- the agent box ------------------------------------------------------------

module "agent" {
  source = "./modules/agent"

  name         = "signalbox"
  vpc_id       = module.agent_network.vpc_id
  subnet_id    = module.agent_network.workload_subnet_id
  admin_cidr   = var.admin_cidr
  console_port = var.console_port
  key_name     = var.key_name
  kit_repo_url = var.kit_repo_url
  kit_ref      = var.kit_ref
  targets      = local.target_brief
}

# --- the targets --------------------------------------------------------------

module "target" {
  source   = "./modules/target"
  for_each = { for t in var.targets : t.name => t }

  name       = each.value.name
  port       = each.value.port
  vpc_id     = module.target_network[each.key].vpc_id
  subnet_id  = module.target_network[each.key].workload_subnet_id
  private_ip = local.target_private_ips[each.key]
  key_name   = var.key_name

  # The source its service port is admitted from - and there is no route from
  # that VPC to this one, which is the whole arrangement in one argument.
  agent_vpc_cidr = module.agent_network.vpc_cidr
}
