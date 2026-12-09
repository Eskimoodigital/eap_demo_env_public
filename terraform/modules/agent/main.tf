# The agent box: the one machine in the rig with an address of its own, running
# the console that drives an agent at the targets. How many of those there are
# is `var.targets`' length, two by default - a count written here instead would
# be wrong for anyone who changed it.
#
# IT IS THE ONLY INSTANCE THAT FETCHES ANYTHING. First boot installs git -
# Amazon Linux 2023 ships none - clones this kit and runs
# `install/agent-box.sh`, which is the same script a customer runs by hand on a
# machine of their own. Terraform is a front door onto that script and not a
# second way of installing the console.
#
# ITS ADDRESS ARRIVES AFTER IT BOOTS, and the bootstrap is written for that.
# The subnet auto-assigns no public address, so until terraform associates the
# Elastic IP below - a second or two after the instance reaches `running`, which
# may be after cloud-init has already started - this machine can reach nothing.
# The bootstrap therefore waits for egress before it fetches, rather than
# failing on the first `git clone` and leaving a box that looks built.
#
# WHAT IT DOES NOT INSTALL is the part worth reading install/agent-box.sh's own
# header for: the enrolment script pasted from the product's console owns the
# session adapter, the hooks and the console's outbound proxy settings, and
# neither this module nor that script authors any of them.

data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

resource "aws_security_group" "agent" {
  name        = "${var.name}-agent"
  description = "Signal Box agent box: SSH and the console, from admin_cidr only"
  vpc_id      = var.vpc_id

  tags = {
    Name = "${var.name}-agent"
  }
}

resource "aws_vpc_security_group_ingress_rule" "ssh" {
  security_group_id = aws_security_group.agent.id
  description       = "SSH, from the operator's own block"
  cidr_ipv4         = var.admin_cidr
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
}

# THE CONSOLE HAS NO AUTHENTICATION OF ANY KIND, and it binds every interface
# because a console reachable only from localhost cannot be demonstrated. This
# rule is therefore the whole of the access control on it, which is why
# `admin_cidr` has no default and refuses 0.0.0.0/0.
resource "aws_vpc_security_group_ingress_rule" "console" {
  security_group_id = aws_security_group.agent.id
  description       = "the console, from the operator's own block; it has no authentication"
  cidr_ipv4         = var.admin_cidr
  ip_protocol       = "tcp"
  from_port         = var.console_port
  to_port           = var.console_port
}

resource "aws_vpc_security_group_egress_rule" "all" {
  security_group_id = aws_security_group.agent.id
  description       = "the kit, the package repositories, npm and the model API"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

resource "aws_instance" "agent" {
  ami                    = data.aws_ssm_parameter.al2023.value
  instance_type          = var.instance_type
  subnet_id              = var.subnet_id
  vpc_security_group_ids = [aws_security_group.agent.id]
  key_name               = var.key_name

  # The Elastic IP below is the address, so the auto-assigned one is declined:
  # an instance that had both would answer on an address that changes on every
  # stop and start, and the outputs would name the other one.
  associate_public_ip_address = false

  user_data = templatefile("${path.module}/templates/user-data.sh.tftpl", {
    kit_repo_url = var.kit_repo_url
    kit_ref      = var.kit_ref
    console_port = var.console_port
    admin_cidr   = var.admin_cidr
    targets      = var.targets
  })

  tags = {
    Name = "${var.name}-agent"
  }
}

# A stable address, because it is printed in the outputs, pasted into a browser
# and used for SSH. An auto-assigned address changes on every stop and start,
# which during an evaluation means the URL a customer wrote down stops working.
resource "aws_eip" "agent" {
  domain = "vpc"

  tags = {
    Name = "${var.name}-agent"
  }
}

resource "aws_eip_association" "agent" {
  instance_id   = aws_instance.agent.id
  allocation_id = aws_eip.agent.allocation_id
}
