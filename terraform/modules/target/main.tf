# One demonstration target: an Amazon Linux 2023 instance with no public
# address, running the kit's own HTTP listener on one port, answering every
# request with its own name.
#
# HOW A MACHINE WITH NO EGRESS GETS THE LISTENER. A target must not have a
# public address - one would be a hole in the demonstration that no acceptance
# check can see - and it has no NAT gateway either, so it can fetch nothing: not
# this kit, not a package, nothing. So the listener is not fetched. It is
# rendered into the instance's user-data by `templatefile` below, read from
# `targets/listener.py`: the same file `install/target.sh` copies, so there is
# one source of truth for the code and two ways of delivering it.
#
# The cost of that, stated plainly: this is the one place in the kit where the
# install script is not the thing that runs. The unit it writes is the same unit
# `install/target.sh` writes, deliberately - same path, same name, same two
# environment variables - so a box built either way looks the same to
# `install/doctor.sh` and to anyone reading it.
#
# THE LISTENER HAS NO SHEBANG AND GUARDS NEITHER VARIABLE. It is read as a
# module by an interpreter the unit names, and an unset SERVICE_NAME is a bare
# KeyError at start-up rather than a message. Both variables are therefore set
# in the unit, and the unit is the only thing that starts it.

data "aws_ssm_parameter" "al2023" {
  # The current Amazon Linux 2023 image for arm64, from the public parameter
  # AWS keeps for it. A pinned AMI id would be region-specific and would go
  # stale; this resolves per region and per apply.
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64"
}

resource "aws_security_group" "target" {
  name        = "${var.name}-target"
  description = "Signal Box demo target ${var.name}: its one service port, from the agent VPC only"
  vpc_id      = var.vpc_id

  tags = {
    Name = "${var.name}-target"
  }
}

# THE SOURCE IS THE AGENT VPC'S BLOCK, WHICH HAS NO ROUTE TO THIS ONE. That is
# the point of writing it this way rather than as 0.0.0.0/0 or as the agent's
# own security group: when the product grants a path, the traffic arrives from
# an address in that block and this rule already admits it. Until then nothing
# arrives at all, and the security group is not what is standing in the way.
resource "aws_vpc_security_group_ingress_rule" "service" {
  security_group_id = aws_security_group.target.id
  description       = "the one port this target serves"
  cidr_ipv4         = var.agent_vpc_cidr
  ip_protocol       = "tcp"
  from_port         = var.port
  to_port           = var.port
}

# Egress is open and it does not matter: with no public address and no NAT
# gateway this instance has nowhere to send anything. Open rather than closed
# for the same reason as the rule above - so that the security group is never
# the thing that explains a failure.
resource "aws_vpc_security_group_egress_rule" "all" {
  security_group_id = aws_security_group.target.id
  description       = "unrestricted, and unusable: this instance has no route out"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

resource "aws_instance" "target" {
  ami                    = data.aws_ssm_parameter.al2023.value
  instance_type          = var.instance_type
  subnet_id              = var.subnet_id
  private_ip             = var.private_ip
  vpc_security_group_ids = [aws_security_group.target.id]
  key_name               = var.key_name

  # NO PUBLIC ADDRESS, written down rather than left to the default. The subnet
  # does not auto-assign one either, and there is no Elastic IP in this module.
  associate_public_ip_address = false

  user_data = templatefile("${path.module}/templates/user-data.sh.tftpl", {
    service_name = var.name
    service_port = var.port

    # The one source of truth for the listener's code, read from the same file
    # install/target.sh copies onto a machine by hand. The path is relative to
    # this module, which is `terraform/modules/target` inside the kit, so three
    # levels up is the kit's root.
    listener_source = file("${path.module}/../../../targets/listener.py")

    # The privilege decision, taken here so the rendered unit carries an answer
    # rather than a conditional: the same rule install/target.sh applies, which
    # is that a port below 1024 can be bound by nothing but root, and anything
    # above it runs as an unprivileged account that this bootstrap creates.
    run_user    = var.port < 1024 ? "root" : "signalbox-target"
    create_user = var.port >= 1024
  })

  tags = {
    Name = "${var.name}-target"
  }
}
