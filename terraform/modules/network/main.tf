# One VPC of the rig: an internet gateway, a workload subnet with a default
# route through it, and a sensor subnet with a route table of its own and no
# default route at all.
#
# THE SENSOR SUBNET IS THE LEAST OBVIOUS AND MOST IMPORTANT THING IN THIS
# CONFIGURATION. The product being demonstrated works by placing an appliance
# inside each network and granting one path, for one workload, for as long as it
# is needed. It needs somewhere to put that appliance, and that somewhere has to
# be a subnet the rig is not already using - so one is carved out here, left
# empty, and given its own route table.
#
# WHY ITS OWN ROUTE TABLE, AND WHY THAT TABLE HAS NO DEFAULT ROUTE: a subnet
# with no route table of its own inherits the VPC's main table, and whatever is
# in the main table today is not a decision anybody recorded. A table of its own
# with nothing in it but the VPC's implicit local route is a decision, and it is
# the one the estate this kit came from makes for the same subnets. Adding a
# default route here would send a sensor's traffic out of the internet gateway,
# which is not how it reaches anything.
#
# NOTHING IN THIS CONFIGURATION PUTS ANYTHING IN THE SENSOR SUBNET. It is
# deliberately empty on the day the rig is built; the appliance arrives from the
# product's console afterwards. Find it by its Name tag, or in the terraform
# output.
#
# THERE IS NO ROUTE OUT OF THIS VPC TO ANY OTHER. Three of these are built and
# none of them is peered, attached to a transit gateway, joined by a VPN or
# reachable through a PrivateLink endpoint. That is not an omission to be fixed:
# a path between two of these VPCs is precisely what the product is being asked
# to provide, and a route added here would demonstrate the opposite.

resource "aws_vpc" "this" {
  cidr_block           = var.cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = var.name
  }
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id

  tags = {
    Name = var.name
  }
}

# One availability zone, named rather than left to AWS to choose, so that the
# workload subnet and the sensor subnet land in the same one. A sensor serving a
# workload in another zone would cross a zone boundary for every packet, and a
# second zone buys this rig nothing: it demonstrates a path, not an SLA.
data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  zone = data.aws_availability_zones.available.names[0]

  # Two subnets out of the VPC's block, at offsets 0 and 1 - /24s at the default
  # addressing, which is the scheme the estate this kit was cut from uses.
  workload_cidr = cidrsubnet(var.cidr, 4, 0)
  sensor_cidr   = cidrsubnet(var.cidr, 4, 1)
}

resource "aws_subnet" "workload" {
  vpc_id            = aws_vpc.this.id
  cidr_block        = local.workload_cidr
  availability_zone = local.zone

  # NO AUTO-ASSIGNED PUBLIC ADDRESS, in either VPC kind. The agent box gets an
  # Elastic IP, which is stable and recorded in the outputs; a target gets
  # nothing, because a target with a public address is a hole in the
  # demonstration that no acceptance check can see. Writing `false` where the
  # default is already false is deliberate: it is the argument a reviewer looks
  # for, and an absent argument says nothing about what was intended.
  map_public_ip_on_launch = false

  tags = {
    Name = "${var.name}-workload"
  }
}

resource "aws_route_table" "workload" {
  vpc_id = aws_vpc.this.id

  tags = {
    Name = "${var.name}-workload"
  }
}

# The only route this module writes, and its target is an internet gateway. The
# agent box needs it to fetch the kit, npm and the model API; a target has no
# address, so it has nothing to send.
resource "aws_route" "workload_default" {
  route_table_id         = aws_route_table.workload.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this.id
}

resource "aws_route_table_association" "workload" {
  subnet_id      = aws_subnet.workload.id
  route_table_id = aws_route_table.workload.id
}

resource "aws_subnet" "sensor" {
  vpc_id                  = aws_vpc.this.id
  cidr_block              = local.sensor_cidr
  availability_zone       = local.zone
  map_public_ip_on_launch = false

  tags = {
    Name = "${var.name}-sensor"
    Role = "sensor"
  }
}

# Its own table, and nothing is ever routed into it. There is no aws_route
# resource naming this table anywhere in the configuration, and that absence is
# checked before the kit is published.
resource "aws_route_table" "sensor" {
  vpc_id = aws_vpc.this.id

  tags = {
    Name = "${var.name}-sensor"
  }
}

resource "aws_route_table_association" "sensor" {
  subnet_id      = aws_subnet.sensor.id
  route_table_id = aws_route_table.sensor.id
}
