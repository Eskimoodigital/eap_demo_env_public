"""HTTP surface for the agent UI.

NOTHING HERE CALLS EAP. The claimant keeps no control-plane route -- that is
what this deployment's own acceptance check proves, and a wall panel would need
one. The UI speaks only for the agent; EAP speaks for itself, in its own tab.
"""
from __future__ import annotations

import base64
import json
import os
import pathlib
import uuid

from fastapi import FastAPI, HTTPException, Request
from fastapi.responses import JSONResponse, StreamingResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel

from . import adapters, runs

HERE = pathlib.Path(__file__).resolve().parent
ADAPTER_ROOT = HERE.parent / "adapters"
STATIC_ROOT = HERE.parent / "static"

# Attribution is per source address and every run shares this host's. A
# recorded decision: the record downgrades itself to cohort, and the UI says
# so. Not a constant to be "improved" -- earning a better grade needs an
# address per session.
GRADE = "cohort"

# WHAT AN ADAPTER IS ALLOWED TO SEE OF THIS PROCESS'S ENVIRONMENT, named one
# variable at a time. runs.py used to hand the child a copy of the whole of
# os.environ, and the systemd unit's EnvironmentFile -- written by this
# console's own deploy -- puts ANTHROPIC_API_KEY and EVA_LAMBDA_DEMO_SECRET in
# it, so an agent with Bash, driven by a prompt a prospect typed on screen,
# could print both. The claimant deliberately carries no AWS credentials for
# exactly that reason: an instance profile is two commands from inside any
# process on the box. Honouring that literally while leaving the two secrets
# that ARE here inheritable is the same exposure under a different name.
#
# ANTHROPIC_API_KEY is listed because Claude Code cannot call a model without
# it -- the run is the demo. EVA_LAMBDA_DEMO_SECRET is NOT, because no adapter
# uses it: the browser sends it straight to the Function URL, by design, so it
# never needs to exist on the agent's side of the seam at all.
# BOTH, because a deployment may authenticate with the SECOND one. Discovered
# on a live deployment of 28 Sep 2026: the credential file on that host carried
# a CLAUDE_CODE_OAUTH_TOKEN, not an ANTHROPIC_API_KEY -- the credential the
# demos had been running on all along. With only the first name here the token
# never reached the adapter and `claude -p` would have authenticated as nobody,
# which reaches the browser as a dead run.
#
# They are NOT interchangeable. The OAuth token is what the `claude` CLI accepts;
# the API key is what Anthropic's HTTP API accepts. A deployment may hold either
# or both, so both travel and each adapter uses what it understands. An early
# design question asked "one key or two" and this is the answer reality gave:
# two names, one of which is usually absent.
#
# EVA_LLM_BASE / EVA_LLM_KEY point at a local model an adapter can be given
# instead of Anthropic's API. An OAuth token cannot drive one, because
# Anthropic's /v1/messages refuses that token, and Bedrock is not an option on
# a host that holds no AWS credentials by design.
# EVA_LLM_TIMEOUT is optional and travels with them so the two consumers cannot
# disagree about how long the model gets.
#: The proxy variables were added on 29 Oct 2026, and the reason is the whole
#: point of the claimant. The console's service had them, but this list is an
#: ALLOWLIST and the agent is a child process that gets only what is named
#: here - so the agent's own egress went DIRECT, around the sensor, while the
#: console's did not. Measured from a prompt: www.google.com answered 200 and
#: www.github.com 301, which the sensor refuses for a claimant holding no
#: grant. An agent whose egress is ungoverned is the one thing this demo must
#: not show.
#:
#: Both letter cases travel, for the readers that differ: the Claude Code CLI
#: is Node and reads the uppercase names (only with NODE_USE_ENV_PROXY set),
#: while anything the agent runs in Python or curl reads the lowercase ones.
#: Dropping either case leaves half the agent's traffic unproxied.
#: The telemetry half, added 16 Nov 2026. THE AGENT IS THE ONLY PROCESS THAT
#: EXPORTS ANYTHING -- this server holds no exporter and emits no span -- so a
#: variable the deploy ships to the service and this list omits leaves the
#: console configured for telemetry and silently delivering none. That is the
#: third time this exact allowlist shape has dropped a value here (the proxy
#: set, measured on a demonstration estate on 29 Oct 2026; `targets` in
#: FN_KEYS below), which is why the deploy's own checks assert both directions
#: rather than this list's contents. Names copied from the product's own agent
#: telemetry manifest; the two OTEL_METRICS_INCLUDE_* keys carry `false` and
#: are passed through so that the agent is told `false` rather than left to
#: its own default.
TELEMETRY_ENV_PASSTHROUGH = ("CLAUDE_CODE_ENABLE_TELEMETRY",
                             "CLAUDE_CODE_ENHANCED_TELEMETRY_BETA",
                             "OTEL_TRACES_EXPORTER",
                             "OTEL_EXPORTER_OTLP_TRACES_PROTOCOL",
                             "OTEL_EXPORTER_OTLP_TRACES_ENDPOINT",
                             "OTEL_METRICS_INCLUDE_SESSION_ID",
                             "OTEL_METRICS_INCLUDE_ACCOUNT_UUID")

ADAPTER_ENV_PASSTHROUGH = ("ANTHROPIC_API_KEY", "CLAUDE_CODE_OAUTH_TOKEN",
                           "EVA_LLM_BASE", "EVA_LLM_KEY", "EVA_LLM_TIMEOUT",
                           "HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY",
                           "http_proxy", "https_proxy", "no_proxy",
                           "NODE_USE_ENV_PROXY") + TELEMETRY_ENV_PASSTHROUGH

app = FastAPI(title="EVA agent demo")
# A run POSTed but never streamed (GET .../events never called) never has its
# entry removed here -- only stream()'s finally pops it. That's a dict-entry
# leak, not a process leak: the run's own watchdog still kills its adapter's
# process group after timeout_s regardless of whether anyone ever streamed
# it. Demo scope: no eviction machinery for the dict entry itself.
_RUNS: dict[str, runs.Run] = {}


class RunRequest(BaseModel):
    prompt: str
    framework: str


@app.exception_handler(adapters.BadAdapter)
def bad_adapter(request: Request, exc: adapters.BadAdapter) -> JSONResponse:
    """A malformed manifest is a 500 that NAMES THE FILE, not a traceback.

    adapters.discover() raises BadAdapter precisely so the routes do not fail
    with an opaque stack trace -- but nothing caught it, so the wrap bought
    nothing: Starlette returned a plain-text 500 whose body app.js then tried
    to parse as JSON, and the rejected promise left the Run button doing
    nothing at all, with no message anywhere. 500 is the honest code: a
    manifest this server ships is broken, which is the server's fault, not the
    caller's -- but the body has to say which file, because whoever is looking
    at the page is the one who can fix it.
    """
    return JSONResponse(status_code=500, content={"detail": str(exc)})


@app.get("/api/frameworks")
def frameworks():
    return [{"name": a.name, "label": a.label, "caveat": a.caveat}
            for a in adapters.discover(ADAPTER_ROOT).values()]


# --- the instance this is running on -------------------------------------------
#
# WHY THE PRIVATE IP IS ON SCREEN AND NOT, SAY, THE INSTANCE TYPE. The page
# already states `Attribution grade: cohort` and the caveat that a refused
# attempt on this shared address may be filed against a concurrent run rather
# than this one. The private IPv4 IS that address -- it is what EAP attributes
# by, and it is the string EAP's own refusals name ("subnet 198.51.100.16/28
# may not use profile ...", measured on a demonstration estate 5 Oct 2026). So
# it turns the caveat from a claim into something the room can point at. The
# instance id is here because it is what correlates this page with the console
# and with an audit row, and it is what a teardown targets. Nothing else was
# added: a value reaching this dict is not a reason to render it, and neither
# AZ nor instance type changes anything a viewer would do.
#
# THIS IS NOT A CONTROL-PLANE CALL, and the module docstring's rule stands. IMDS
# is the instance asking about itself over a link-local address; it is not EAP,
# it crosses no route, and the claimant still holds no EAP address, no session
# token and no HTTP client pointed at one.
#
# WHITELISTED, NEVER PROXIED, and that is the whole safety argument. Exactly two
# paths are read. `/latest/user-data` is NOT one of them (this console's own
# deploy writes it, and a general proxy would publish whatever a future edit
# puts there) and neither is `/latest/meta-data/iam/` -- that one is empty only
# because run-instances passes no --iam-instance-profile, which is a property of
# the deploy rather than of this file. A route that forwarded arbitrary IMDS
# paths would hand an agent with Bash, driven by a prompt typed on screen,
# whatever the next person attaches.
IMDS = "http://169.254.169.254"
IMDS_FIELDS = {"private_ipv4": "local-ipv4", "instance_id": "instance-id"}
_INSTANCE: dict | None = None


def _imds(path: str, token: str | None, timeout: float) -> str | None:
    import urllib.error, urllib.request
    req = urllib.request.Request(f"{IMDS}/latest/{path}")
    if token:
        req.add_header("X-aws-ec2-metadata-token", token)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.read().decode().strip() or None
    except Exception:
        # Off EC2 this is a connection refusal in milliseconds; on EC2 with
        # IMDSv2 enforced and no token it is a 401. Both mean "no answer", and
        # neither is this page's problem to report.
        return None


def instance_facts(timeout: float = 1.0) -> dict:
    """The two fields above, or {} anywhere that is not an EC2 instance.

    CACHED, INCLUDING THE EMPTY RESULT. Neither value can change under a running
    process -- an instance cannot be re-identified or re-addressed in place --
    so a per-request fetch would buy nothing and cost a link-local round trip on
    every page load. Caching the MISS matters more: on a laptop this is a
    connection refusal, and without the cache every request would pay for it
    again -- which is every request on any host that is not an EC2 instance.
    """
    global _INSTANCE
    if _INSTANCE is not None:
        return _INSTANCE
    token = None
    try:  # IMDSv2 first; v1 still answers when the hop is configured for it
        import urllib.request
        tok_req = urllib.request.Request(
            f"{IMDS}/latest/api/token", method="PUT",
            headers={"X-aws-ec2-metadata-token-ttl-seconds": "60"})
        with urllib.request.urlopen(tok_req, timeout=timeout) as r:
            token = r.read().decode().strip() or None
    except Exception:
        token = None
    out = {}
    for key, path in IMDS_FIELDS.items():
        value = _imds(f"meta-data/{path}", token, timeout)
        if value:
            out[key] = value
    _INSTANCE = out
    return out


@app.get("/api/config")
def config():
    # Built as a dict rather than returned as a literal: a later
    # `lambda_demo` key is added here, and a literal would have to be rewritten.
    cfg = {
        "grade": GRADE,
        "estate": os.environ.get("EVA_ESTATE", "unknown"),
        "default_prompt": os.environ.get("EVA_DEFAULT_PROMPT", ""),
        # {} off EC2, and the page renders nothing rather than "unknown" --
        # same reasoning as lambda_demo below. A row that says it does not know
        # where it is running is worse than no row: it reads as a fault in the
        # demo rather than as a laptop.
        "instance": instance_facts(),
    }
    # The Event Driven Architecture panel is hidden, not erroring, when no
    # Lambda demo was deployed here -- an environment that never provisioned
    # it has nothing to trigger. The secret rides along because the BROWSER
    # makes the call directly, with no route through this server -- WHICH IS
    # ONLY SAFE WHILE THE PAGE ITSELF IS RESTRICTED. This console binds every
    # interface and has no authentication of any kind, so anything that can
    # reach the port is handed this value. A security group, a host firewall
    # rule or an equivalent in front of it is the condition, and meeting it
    # belongs to the installation rather than to this file.
    url = os.environ.get("EVA_LAMBDA_DEMO_URL")
    # The panel must NAME which estate it is talking to.
    # "unknown" answers that with nothing -- an operator reading the panel
    # cannot tell whether the estate genuinely wasn't recorded or the label
    # just never got set. Say plainly that it is unconfigured instead.
    cfg["lambda_demo"] = None if not url else {
        "url": url,
        "estate": os.environ.get("EVA_LAMBDA_DEMO_ESTATE") or "estate not configured (EVA_LAMBDA_DEMO_ESTATE unset)",
        "secret": os.environ.get("EVA_LAMBDA_DEMO_SECRET", ""),
    }
    cfg["lambda_fns"], err = lambda_fns()
    # NOT SILENT ON A BAD LIST. The panel being hidden is right for an
    # environment that never deployed these functions, and wrong for one whose
    # list failed to parse -- and the two look identical from the browser. The
    # same silence once left /api/config answering lambda_demo: null with half
    # the product missing and no error anywhere to say why (see the comment on
    # lambda-demo.url in that demo's own deploy). So a malformed list says so on
    # screen, naming no value from inside it.
    if err:
        cfg["lambda_fns_error"] = err
    return cfg


#: What a function entry may carry to the browser, named one key at a time. An
#: entry is written by the sweep demo's own deploy, so this is not a trust
#: boundary -- it is the same discipline as the adapter environment allowlist
#: above: a key added to the file later does not silently reach the page, and a
#: reader of this list can see everything the browser is given.
#: `targets` was added on 24 Oct 2026: the deploy prefills each sweep box
#: from the plan's target rows so a demo starts by pressing Run. It arrived
#: in the file first and this list dropped it, which is the discipline above
#: working - naming it here is the decision to let it through.
FN_KEYS = ("name", "label", "profile", "url", "secret", "estate", "targets")


def lambda_fns() -> tuple[list, str]:
    """The sweep functions from EVA_LAMBDA_FNS, and an error to show if the
    value is set but unusable.

    ONE VARIABLE HOLDING A LIST, so a third function is a config change rather
    than a UI change -- EVA_LAMBDA_DEMO_URL and its two siblings needed a new
    name, a new carry step in the deploy and a new branch on the page for
    each one.
    """
    raw = os.environ.get("EVA_LAMBDA_FNS", "").strip()
    if not raw:
        return [], ""
    # EITHER FORM. A laptop or a docker run sets the JSON directly; the claimant
    # gets BASE64, because systemd's EnvironmentFile parser processes quotes
    # inside an unquoted value and would hand us `[{name:x}]` with every `"`
    # stripped -- valid-looking, unparseable, and silent. Decided by the first
    # character rather than by trying and falling back: a fallback would turn a
    # genuinely malformed list into "not base64 either", which names neither
    # problem.
    if raw[0] not in "[{":
        try:
            raw = base64.b64decode(raw, validate=True).decode()
        except (ValueError, UnicodeDecodeError) as exc:
            return [], f"EVA_LAMBDA_FNS does not start with [ or {{ and is not base64: {exc}"
    try:
        parsed = json.loads(raw)
    except ValueError as exc:
        # The exception text is json's own ("Expecting value: line 1 column 1"),
        # which describes the shape and quotes no content -- so a secret inside
        # a half-written file cannot ride out on it.
        return [], f"EVA_LAMBDA_FNS is set but is not JSON: {exc}"
    if not isinstance(parsed, list):
        return [], f"EVA_LAMBDA_FNS must be a JSON list, got {type(parsed).__name__}"
    out = []
    for i, item in enumerate(parsed):
        if not isinstance(item, dict):
            return [], f"EVA_LAMBDA_FNS[{i}] is not an object"
        if not item.get("url") or not item.get("name"):
            return [], f"EVA_LAMBDA_FNS[{i}] needs both a name and a url"
        out.append({k: item.get(k, "") for k in FN_KEYS})
    return out, ""


@app.post("/api/runs")
def create_run(req: RunRequest):
    if not req.prompt.strip():
        raise HTTPException(400, "the prompt is empty")
    found = adapters.discover(ADAPTER_ROOT)
    if req.framework not in found:
        raise HTTPException(400, f"no framework {req.framework!r}")
    rid = uuid.uuid4().hex
    # env= is passed EXPLICITLY, never left to default: runs.py hands the child
    # exactly what it is given plus the bare execution context, so anything not
    # named in ADAPTER_ENV_PASSTHROUGH above simply does not exist on the
    # agent's side.
    _RUNS[rid] = runs.start(found[req.framework], {"run_id": rid, "prompt": req.prompt},
                            env={k: os.environ[k] for k in ADAPTER_ENV_PASSTHROUGH
                                 if k in os.environ})
    return {"run_id": rid}


@app.post("/api/runs/{run_id}/cancel")
def cancel(run_id: str):
    """Kill the run's process group NOW, because closing the stream cannot.

    stream() below relays a SYNCHRONOUS generator, so Starlette runs it in a
    worker thread that sits blocked in `for line in self._p.stdout` (runs.py).
    Closing the EventSource cannot unblock a thread: the disconnect is noticed
    only when that read returns -- the next time the adapter writes anything,
    or at the 180s watchdog -- while the page has already told the operator the
    run stopped. The case that breaks is exactly the one the button exists for,
    a hung agent emitting nothing, and on stage it contradicts the claim the
    whole demo leans on (a path lives only as long as its session) for up
    to three minutes. run.cancel() killpg's the group, which closes the
    adapter's stdout and unblocks that thread in the same move.

    The entry is deliberately NOT popped here: stream()'s finally owns removal,
    and popping it from under a live stream would give one dict key two owners.
    cancel() is idempotent, so a second press costs nothing.
    """
    run = _RUNS.get(run_id)
    if run is None:
        # 404, not a cheerful 204: an id this server does not know means the
        # page is talking about a run that already ended or never started, and
        # answering OK would let a broken run id look like a working cancel --
        # which is the failure this whole route exists to remove.
        raise HTTPException(404, "no such run")
    run.cancel()
    return {"cancelled": run_id}


@app.get("/api/runs/{run_id}/events")
def stream(run_id: str):
    run = _RUNS.get(run_id)
    if run is None:
        raise HTTPException(404, "no such run")

    def gen():
        try:
            for ev in run.events():
                yield f"data: {json.dumps(ev)}\n\n"
        finally:
            # Client disconnect lands here. cancel() is idempotent.
            run.cancel()
            _RUNS.pop(run_id, None)

    return StreamingResponse(gen(), media_type="text/event-stream",
                             headers={"Cache-Control": "no-cache",
                                      "X-Accel-Buffering": "no"})


# --- static files, which must NOT be served from a stale browser cache --------
#
# `Cache-Control: no-cache` does NOT mean "do not cache". It means "cache, but
# revalidate before reuse" -- the browser still sends If-None-Match and still
# gets a 304 with an empty body when nothing changed, so the cost is one
# conditional request per asset, not a re-download. That is the correct trade
# for a page whose whole purpose is to be redeployed and looked at again.
#
# WHY THIS EXISTS. StaticFiles sets etag and last-modified and NO Cache-Control
# at all, which leaves the browser free to apply heuristic freshness and serve
# index.html and app.js from cache WITHOUT asking. The new "Running on" row was
# once reported missing from a deployed page while that page's server was
# demonstrably serving it. A stale index.html is the failure mode that
# produces exactly that, and it is worse than it looks: the cached page has no
# `#instance-row`, so `$('instance-row').hidden = false` throws on null and
# every later line in that init -- the frameworks dropdown included -- silently
# does not run. One stale asset presents as several unrelated faults.
#
# NOT VERSIONED FILENAMES, deliberately: these are shipped by `tar` from a
# working tree by this console's own deploy, not built, so there is no build
# step to stamp a hash into and a hand-maintained query string is one more
# thing to forget on exactly the deploy that needed it.
class NoStaleStatic(StaticFiles):
    async def get_response(self, path: str, scope):
        response = await super().get_response(path, scope)
        response.headers.setdefault("Cache-Control", "no-cache")
        return response


if STATIC_ROOT.exists():
    app.mount("/", NoStaleStatic(directory=STATIC_ROOT, html=True), name="static")
