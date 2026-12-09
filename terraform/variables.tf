# The inputs. Two of the nine have no default at all - admin_cidr and key_name,
# each for a reason given on the variable itself. The other seven have one a
# customer has no reason to think about until it collides with something they
# already own.

variable "region" {
  description = "AWS region to build the rig in. Any region will do: the rig builds in a single availability zone and nothing here is region-specific."
  type        = string
  default     = "us-east-1"
}

variable "base_cidr" {
  description = "The block the whole rig is carved out of: a sixteenth of it per VPC, and a sixteenth of that per subnet - so one /20 per VPC and /24 subnets at the default. Overridable because a customer's own estate may well already use the default."
  type        = string
  default     = "10.80.0.0/16"

  validation {
    # Four bits for the VPC and four for the subnet, so a /20 here leaves /28s -
    # which is the smallest subnet AWS will create. Caught with the variable's
    # own name rather than left to cidrsubnet, whose error names an offset and a
    # prefix length and not the thing that has to change.
    condition     = can(cidrnetmask(var.base_cidr)) && try(tonumber(regex("/(\\d+)$", var.base_cidr)[0]) <= 20, false)
    error_message = "base_cidr must be an IPv4 CIDR of /20 or shorter: the rig takes a sixteenth of it per VPC and a sixteenth of that per subnet, and /28 is the smallest subnet AWS will create."
  }
}

variable "admin_cidr" {
  description = "The one block allowed to reach the agent box's SSH and its console. YOUR address, not a range you administer: the console has no authentication of any kind."
  type        = string

  # NO DEFAULT, AND THAT IS THE POINT. A default here would be either wrong for
  # every customer or 0.0.0.0/0, and 0.0.0.0/0 would put an unauthenticated
  # console - one that drives an agent with a model credential on it - in front
  # of the whole internet. There is no value this file could carry that a
  # customer would not have to replace, so terraform asks for it instead.
  #
  # The validation then closes the obvious way round the missing default. It is
  # not a substitute for it: a customer who genuinely wants a wide block can
  # still give one, just not the widest possible one by accident.
  validation {
    condition     = can(cidrnetmask(var.admin_cidr)) && var.admin_cidr != "0.0.0.0/0"
    error_message = "admin_cidr must be an IPv4 CIDR and must not be 0.0.0.0/0: the console it opens has no authentication, so give your own address, e.g. 203.0.113.4/32. If you move about, give the address you are at now and re-apply when it changes, or put the rig behind your own VPN's egress block - do not widen this to cover every address you might ever have."
  }
}

variable "key_name" {
  description = "An EC2 key pair that already exists in this region. This configuration creates no key pair and writes no private key to state."
  type        = string
}

variable "targets" {
  description = "The demonstration targets, one VPC and one instance each. A name and the port it answers on; the name is what the listener puts in its reply, so two targets can never be confused."
  type = list(object({
    name = string
    port = number
  }))

  # Two by default, which is what makes this rig three VPCs: one for the agent
  # box and one per target. The names and ports are the two in the kit's own
  # README and in install/agent-box.sh's usage, so a customer who changes
  # nothing gets the documented example.
  default = [
    { name = "build-registry", port = 5000 },
    { name = "data-api", port = 8000 },
  ]

  validation {
    # One VPC per target out of base_cidr's /20s, plus the agent's. The upper
    # bound is the arithmetic rather than a policy: a /16 holds sixteen /20s.
    condition     = length(var.targets) >= 1 && length(var.targets) <= 15
    error_message = "give between 1 and 15 targets: each one gets a VPC of its own out of base_cidr."
  }

  validation {
    condition     = length(distinct([for t in var.targets : t.name])) == length(var.targets)
    error_message = "every target needs a distinct name: the name is how a dial's answer is attributed, so two targets sharing one makes the demonstration unreadable."
  }

  validation {
    condition     = alltrue([for t in var.targets : t.port > 0 && t.port <= 65535])
    error_message = "every target's port must be between 1 and 65535."
  }
}

variable "console_port" {
  description = "The port the agent console listens on. Opened to admin_cidr and nothing else."
  type        = number
  default     = 8080

  validation {
    condition     = var.console_port > 0 && var.console_port <= 65535
    error_message = "console_port must be between 1 and 65535."
  }
}

variable "kit_repo_url" {
  description = "Where the agent box fetches this kit from at first boot, as a URL `git clone` can use with NO INTERACTIVE CREDENTIALS. The default is this kit's own public repository; override it with your own mirror, an internal host, or a URL carrying a token if you are working from a private fork."
  type        = string
  default     = "https://github.com/Eskimoodigital/eap_demo_env_public.git"

  # THE DEFAULT IS A PUBLIC REPOSITORY, and that is what makes an apply which
  # sets nothing but admin_cidr and key_name reach a working console. First
  # boot is unattended and has no terminal, so the value here has to be one a
  # machine with no credentials can clone: a URL that cannot be cloned fails on
  # an instance nobody is watching, and the symptom is the one the agent
  # module's header warns about - SSH works, no console.
  #
  # IF YOU ARE WORKING FROM A PRIVATE FORK of this kit, the default is not
  # yours and this setting is. Give a URL this box can clone without being
  # asked for anything - your own mirror, an internal git host, or a URL with a
  # token in it, accepting that terraform state then holds the token. Or leave
  # the step out entirely: build the rig with `-target` for the networks and
  # targets, then clone your copy onto the agent box yourself and run
  # install/agent-box.sh, which is exactly what first boot would have done.
  validation {
    condition     = can(regex("^(https://|git@|ssh://|file://|/)", var.kit_repo_url))
    error_message = "kit_repo_url must be something `git clone` accepts: an https:// or ssh:// URL, a git@host:path address, or a local path."
  }
}

variable "kit_ref" {
  description = "The branch or tag of kit_repo_url to fetch."
  type        = string
  default     = "main"
}

variable "tags" {
  description = "Extra tags applied to every resource this configuration creates."
  type        = map(string)
  default     = {}
}
