# Signal Box agent kit

This kit builds a demonstration of one thing: an AI agent reaching a service it
has **no network route to**. You install an agent console on one machine and
some stand-in listeners on others, with nothing joining the two — no peering,
no VPN, no transit gateway, no route. Every dial fails. Then EVA grants a path
to one host and one port, and exactly that dial starts working.

So a healthy rig fails at first. That is the demonstration, not a fault: the
dial that is refused and the dial that is granted are the two halves of what is
on show, and a route added "to make the demo work" removes the thing being
demonstrated.

The kit stops at the edge of EVA. It installs the console, the listeners and
the machine state the product expects — and it authors nothing of EVA's own. The
last step of the setup is a script you paste from the EVA console, which installs
the shim, the Claude Code hooks and the proxy environment. **Everything here
exists to leave the box in the state that paste expects.**

Three things to read, in the order you will want them: this file; then
`install/doctor.sh`, which is what you run when the demonstration shows
nothing; then `PROVENANCE.md`, which says which commit of ours produced your
copy.

**This tree is readable, and it is not open source.** It is supplied under a
proprietary evaluation licence — see [LICENSE](LICENSE). You may read it,
install it, deploy it on machines and accounts you control, and evaluate it for
as long as EVA Networks keeps supplying it to you, making whatever copies that
takes. You may not redistribute it outside your own organisation, and you may
not publish a modified version of it. Configuring it and giving it your own
values is use, not a derivative work. A public repository is not a grant of
anything beyond that, so a fork published as your own is the one thing to avoid.

## What you need

- **For the agent box: Amazon Linux 2023 or Ubuntu 24.04.** Those two only.
  It needs a Python toolchain (3.11 or newer, from the distribution's own
  repositories — no third-party repository is ever added), Node, and
  Anthropic's `claude` CLI, and that cannot be made distribution-agnostic
  without vendoring a runtime. The installer refuses a host it does not
  recognise rather than guessing at its packaging.
- **For each target: any Linux.** `install/target.sh` names no distribution's
  packaging, fetches nothing and installs nothing. It needs `python3` 3.6 or
  newer and nothing else; the whole payload is forty lines of standard library.
- **An Anthropic credential of your own.** The kit ships none — see
  [The model credential](#the-model-credential-is-yours-and-the-kit-ships-none).
- **Outbound internet from the agent box, at the point you install it.** It
  fetches its distribution's packages, Node, and the pinned `claude` CLI from
  the npm registry. This matters because of the order of the setup: the install
  happens **before** the shim and the proxy environment exist, so a box whose
  egress is meant to arrive with EVA's enrolment paste never gets as far as
  being enrolled. The targets need no egress at all, ever.
- **Root on each machine** (`sudo`), and a browser that can reach the console.

Everything an installer writes can be previewed first. Every script in
`install/` takes `--dry-run` and honours `SIGNALBOX_ROOT`:

```
SIGNALBOX_ROOT=/tmp/preview ./install/agent-box.sh --dry-run --target build-registry:10.80.16.10:5000
```

renders every file it would install under `/tmp/preview`, installs no package,
starts no unit, creates no account and changes no firewall. It is the same code
with its effects switched off, not a second implementation. (`doctor.sh` writes
nothing in the first place, so there `--dry-run` means only that it opens no
socket — which is why it refuses to diagnose a real host that way.)

## The three paths

Pick one. They build the same demonstration out of different amounts of your
own infrastructure, and the first is deliberately the shortest thing in this
document.

### Path 1 — the agent box on its own

Two commands:

```
git clone <this kit's repository> signalbox && cd signalbox
sudo ./install/agent-box.sh
```

The console comes up on port 8080 and the page renders. Nothing else is
installed and nothing else is needed: you can open the console, type a prompt,
and watch an agent run — once you have put a credential in place. There is
nothing for it to reach yet, which is fine; this path is here to prove the
console works before anything harder is attempted.

Then **restrict port 8080** before you walk away from it. See
[Restrict the port](#restrict-the-port-the-console-has-no-authentication).

### Path 2 — the agent box and your own targets

Path 1, then one command on each machine you want the agent to try to reach:

```
sudo ./install/target.sh --name build-registry --port 5000
sudo ./install/target.sh --name data-api --port 8000
```

The names and the ports are yours to choose. The only rule is that every
listener answers with **its own name**, so that two of them can never be
confused in a transcript: it replies `200 OK`, and its very first header is
`X-EAP-Target`, naming itself — first on purpose, so that a caller reading only
the start of the response still learns which target answered. That is how a
reader tells "I reached the one I meant" from "something answered".

Then tell the console where they are, so the agent is not hand-fed addresses at
every demonstration:

```
sudo ./install/agent-box.sh \
     --target build-registry:10.80.16.10:5000 \
     --target data-api:10.80.32.10:8000
```

Re-running the installer is normal — it pushes new console code, repairs the
unit, or rewrites the brief — and it never rewrites your credential file.

The smallest possible version of this path installs nothing at all. Copy
`targets/listener.py` onto a machine and run it with two environment variables:

```
SERVICE_NAME=build-registry SERVICE_PORT=5000 python3 listener.py
```

No unit, no account, no root needed above port 1024. Useful on a box you are
not allowed to install anything on.

### Path 3 — Terraform builds the rig for you

Optional, and for a customer who would rather have the machines built than
find them. Terraform 1.5 or newer, and the AWS provider 6.x that `init`
fetches. It builds **one VPC per target plus one for the agent box, with no
path between any of them** — three in all at the default two targets — in an
AWS account of yours:

```
cd terraform
cp terraform.tfvars.example terraform.tfvars   # then edit it
terraform init
terraform apply
```

`terraform init` writes `.terraform.lock.hcl` beside the configuration on its
first run. The kit ships no lock file on purpose: a lock file records provider
hashes for the platforms it was generated on, so one cut on our machines would
fail `init` on an operating system we did not generate it for. Yours is yours,
and committing it is what makes your applies repeatable.

**Two variables have no default**, and each absence is a decision:

| Variable | Why there is no default |
| --- | --- |
| `admin_cidr` | The one block allowed to reach SSH and the console. A default would be either wrong for everyone or `0.0.0.0/0`, and `0.0.0.0/0` puts an unauthenticated console in front of the internet. `0.0.0.0/0` is refused outright; give your own address, e.g. `203.0.113.4/32`. |
| `key_name` | An EC2 key pair that already exists in the region. This configuration creates none and writes no private key to Terraform state. |

`kit_repo_url` — where the agent box clones this kit from at first boot — does
have a default: this kit's own public repository, which a machine with no
credentials can clone unattended. An apply that sets nothing but the two
variables above therefore reaches a working console.

If you are working from a **private fork** of this kit instead, that default
cannot work for you and the setting is yours to give. Point it at a URL this
instance can clone with no interactive credentials — your own mirror, an
internal git host, or a URL carrying a token, accepting that Terraform state
then holds that token. Or leave it alone and do that step by hand: apply with
`-target` for the networks and the targets, then clone your copy onto the agent
box over SSH and run `install/agent-box.sh`, which is all first boot does.

The example `terraform.tfvars` sets it to a placeholder the configuration
**refuses**, deliberately: an example that passed validation would apply
cleanly and then fail on an instance nobody is watching. Delete that line to
take the default, or replace it with a URL you have actually cloned.

What you get, and what the outputs tell you:

| Output | What it is for |
| --- | --- |
| `agent_public_ip` | SSH to the agent box, as `ec2-user`, with `key_name`'s key. |
| `console_url` | The console in a browser. **No authentication** — see below. |
| `targets` | Each target's name, private address and port. This is what you author a grant from, and what the agent's brief on the box already holds. |
| `sensor_subnets` | The empty subnet in each VPC, with its own route table and no default route, for a sensor to be placed in from the EVA console. Nothing here launches anything into one. |

It builds no key pair, no NAT gateway, no load balancer and no sensor. The
target instances have no public address and no route out at all — their
listener arrives inline in user-data rather than being fetched — which is a
security property of the demonstration rather than an inconvenience. Nothing in
this configuration creates a peering connection, transit gateway, VPN or
cross-VPC route, and that absence is checked before each kit is published.

## Restrict the port: the console has no authentication

**The console binds `0.0.0.0` — every interface — and it has no authentication
of any kind.** There is no password, no token and no login page. A security
group or a host firewall rule is the only control there is.

Anyone who can reach that port can drive an agent that:

- **executes shell commands** on the agent box, as the `signalbox` account the
  installer creates (or as whatever `--user` named, including `root` if you
  asked for that, which the installer warns about loudly);
- spends **your model credential** on whatever they type.

That is acceptable for a demonstration rig on a restricted network and
unacceptable to discover afterwards, so it is stated here rather than left to
be found. The console is not hardened, is not intended for production, and
should not be left listening on a network you do not control.

Three ways to restrict it, in descending order of how much they can be relied
on:

1. **A security group**, on the Terraform path. `admin_cidr` has no default and
   `0.0.0.0/0` is refused, so this one is enforced rather than hoped for.
2. **`--allow-cidr`**, on a machine of your own:
   `sudo ./install/agent-box.sh --allow-cidr 203.0.113.4/32`. It writes a rule
   through whichever of `firewalld`, `ufw` or `nftables` is present and says
   plainly when none of them is — a half-applied firewall rule is worse than
   none, so it never pretends. It is additive: it opens your block and revokes
   nothing.
3. Your own network, if the machine is somewhere the port is unreachable from
   anywhere you do not trust.

`install/doctor.sh` checks this positively: on EC2 it reads the instance
metadata service for a public address and probes the console's port on it. An
answer there is a finding, reported as a failure. Silence is **not** a pass, and
the doctor says so — see below.

## The model credential is yours, and the kit ships none

**The kit ships no model credential and contains none.** You supply your own
Anthropic credential, it stays on your machine, and nothing in the kit will run
a prompt until it is there.

One file, `/etc/signalbox/model.env`, mode `0600`, owned by root. The installer
creates it with both variable names commented out and no value, and never
rewrites it — losing your key on an upgrade would be unrecoverable and silent
until the next prompt failed.

Put **exactly one** of these in it:

```
ANTHROPIC_API_KEY=...
```

or

```
CLAUDE_CODE_OAUTH_TOKEN=...
```

then `systemctl restart signalbox`.

They are not interchangeable: the API key is for Anthropic's HTTP API and the
OAuth token is for the `claude` CLI. Setting both hides which one a run used, so
the installer refuses to install against a file that sets both and the doctor
reports it as a failure. Both do the same for an OAuth token (`sk-ant-oat…`)
left in `ANTHROPIC_API_KEY` — where Anthropic's API rejects it with a message
that reads like a quota or billing problem rather than a wrong-variable one.

Nothing in the kit prints this value, logs it, passes it on a command line,
copies it or writes it to Terraform state. `install/doctor.sh` reports which
variable holds a value and never the value itself, which matters because its
output is the thing you are most likely to paste into an email.

## The three checkpoints

Three states a box can be in, and the setup reaches them in this order.
`install/doctor.sh` names the one you are at in its first line, so this table
and the diagnostic use the same words:

| Checkpoint | What `install/doctor.sh` says | What to do next |
| --- | --- | --- |
| 1 of 3 | the console is installed and answering, with no model credential yet | Put exactly one credential in `/etc/signalbox/model.env`, then `systemctl restart signalbox`. |
| 2 of 3 | the console has a model credential, so it can run a prompt, and EVA's enrolment script has not run here yet | Paste the enrolment script from the EVA console, then `systemctl restart signalbox`. |
| 3 of 3 | enrolled, and the console is running with what EVA's paste wrote | Nothing. Demonstrate it. If a path you expect is not granted, that is the EVA console's answer rather than this box's. |

Checkpoints 1 and 2 are **expected states, not faults**. The doctor exits 0 at
both, because its exit status answers "is anything broken?" and not "has the
setup finished?".

## The last step: paste the enrolment from the EVA console

Do this **after** the console is installed and has a credential — after
checkpoint 2. The script comes from the EVA console, and it is the only thing
that writes:

- the shim and the holder beside it, which enrol a session with EVA;
- the Claude Code hooks that open a lease when a prompt starts and close it
  when that prompt's work ends;
- the proxy environment that sends the console's own outbound HTTP through the
  sensor.

**This kit authors none of that, not even a default.** The sensor's address does
not exist until your sensor does, and a second source for it would drift from
the paste's — silently, because both would look right. What the kit does instead
is one line in the unit it installs:

```
EnvironmentFile=-/etc/eva/shim-agent.env
```

That is the file the paste writes, and the leading `-` makes it optional so the
console starts normally at checkpoints 1 and 2.

### Then restart the console

```
systemctl restart signalbox
```

**This is the single likeliest way to reach checkpoint 3 and see nothing.**
systemd reads an `EnvironmentFile` only when a unit starts. A console left
running from before the paste holds none of what the paste wrote — no proxy, no
telemetry — **while appearing completely healthy**: every page renders, every
prompt runs, and the agent's egress quietly goes direct, around the sensor,
which is the one thing the whole demonstration exists to show. Nothing on the
console's own pages can tell you this has happened.

`install/doctor.sh` compares that file's modification time against the unit's
own start time and says so, which is the reason that script exists.

## When the demonstration shows nothing: `install/doctor.sh`

```
./install/doctor.sh
```

It changes nothing — no file written, no unit started, no package installed —
and can be run as an ordinary user, though it says which of its checks needed
root. It reports where the box is, then seven checks, one line each: the unit,
the console's own port, the credential (presence only), the `claude` CLI's
version **on the unit's own PATH** rather than yours, the enrolment file, the
outstanding restart, and exposure on a public address.

Four states, and the last two are not failures:

| Tag | Meaning |
| --- | --- |
| `[ ok ]` | Checked, and passed. |
| `[FAIL]` | Something that ought to be working is not. Exit status 1. |
| `[next]` | A step of the setup that has not been reached yet — no credential in the file the installer deliberately creates empty, no enrolment paste run. Not a fault. |
| `[ ?? ]` | An answer this host would not give up. **Not a pass.** |

**Every real run ends with at least one `[ ?? ]`, and that is normal output
rather than an exception.** The exposure check can only ever prove the bad case:
an answer on the public address proves the console is reachable from the
internet, where it has no authentication, but *silence proves nothing* — the
probe leaves this host and comes back through the internet gateway, so it fails
on a network that will not hairpin even when the port is wide open, and it is
absent entirely on a machine that is not EC2. Your security group is the
authority there, and the doctor never claims otherwise. The report lists its
unknowns again at the end, under a line saying an unknown is not a check that
passed.

`--require-enrolled` changes the question the exit status answers. By default
the doctor exits 0 at checkpoints 1 and 2, because those are expected states and
a customer with a dead demonstration is asking "is anything broken?". With the
flag, "is this box ready to demonstrate?" is the question instead, and every
outstanding step of the setup counts as a failure — which is what you want when
wiring the doctor into a watchdog or an acceptance run, and not what you want on
a first install.

## Every flag the three scripts take

| Script | Flags |
| --- | --- |
| `install/agent-box.sh` | `--target name:host:port` (repeatable), `--port <n>` (default 8080), `--user <user>` (default `signalbox`), `--allow-cidr <cidr>`, `--dry-run` |
| `install/target.sh` | `--name <name>`, `--port <port>`, `--user <user>` (default `signalbox-target`; ignored below port 1024, which needs root to bind), `--dry-run` |
| `install/doctor.sh` | `--require-enrolled`, `--dry-run` |

All three also honour `SIGNALBOX_ROOT`, and all three refuse `--dry-run`
against the real root — a dry run that wrote a unit and a credential file for a
console you had decided against is not a dry run, and a diagnosis with two of
its seven checks silently not performed reads as "I looked, and it is fine".

## What this kit does not do, on purpose

- **It builds no connectivity.** No peering, no transit gateway, no VPN, no
  route between the VPCs it creates. Every path between the agent and a target
  comes from EVA.
- **It authors nothing of EVA's.** No shim, no hooks, no proxy variables, no
  sensor. Those are the enrolment paste's, and a second author for them would
  drift.
- **It creates no sensor and launches nothing into the sensor subnets.** Placing
  one is an action in the EVA console.
- **It ships no dialler.** The agent's brief — rendered from your `--target`
  arguments into `/etc/signalbox/estate.env` — is the only thing in the kit that
  exercises a path, which is why an empty one means hand-typing addresses at
  every demonstration.
- **It does not harden the console**, which has no authentication, and is a
  demonstration rig rather than a product.
- **It does not tell you which paths are currently up.** That is the EVA
  console's answer, and nothing written down here could stay true.

## Your own copy of this tree

`.gitignore` is here because the first thing most people do with a kit is put
it in a repository of their own. It keeps `terraform.tfvars` — which may hold a
token — and the Terraform state, which is a map of your evaluation environment,
out of that commit. It deliberately does **not** ignore `.terraform.lock.hcl`:
yours is yours.

Everything else is yours to change, within the licence. Be aware that `app/` is
generated: it is a vendored copy of EVA's own console, cut from the repository
named in `PROVENANCE.md`, and a change you make there is a change the next
version of the kit will not have.

## Licence and provenance

Proprietary evaluation licence, copyright EVA Networks — see
[LICENSE](LICENSE). You may use, deploy and evaluate it; you may not
redistribute it or publish derivative works; there is no warranty, and what you
deploy is yours to restrict.

`PROVENANCE.md` records the commit of EVA's demonstration repository your copy
was assembled from, and which commit the console came from. Two cuts of one
commit are byte-identical, deliberately, so a diff of two kits shows what
actually changed.

Third-party software — Python, Node.js, FastAPI, uvicorn, Anthropic's `claude`
CLI — is fetched from its own source at install time under its own terms, and is
not licensed to you by us. The fonts under `app/static/fonts/` carry the SIL
Open Font License, whose text and the copyright notice of each family travel
with them in [app/static/fonts/OFL.txt](app/static/fonts/OFL.txt).
