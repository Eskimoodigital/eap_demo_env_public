// The page renders only what the agent's own event stream says. It never
// captions anything as a grant or an admission, and it never shows a
// per-session path or lease badge implying resolution the record does not
// have, by design. The attribution grade shown here is the one the backend
// reports for every run (cohort, a recorded decision), not something this
// page infers. Event-to-text rendering lives in render.js and sweep report
// shaping in sweep_report.js, so both can be tested without a DOM; this file
// wires their output into the page.
const $ = (id) => document.getElementById(id);
let es = null, runId = null;
// True only while cancelRun() is waiting on the server. Killing the adapter
// ends the SSE response, and the browser reports that end as an EventSource
// error -- so without this flag a deliberate cancel printed "lost connection
// to the agent" in red, which is both false and exactly the kind of thing a
// customer reads as the demo breaking. Seen on the page, not reasoned about.
let cancelling = false;
// The Lambda demo's URL and shared secret, once /api/config names them. Kept
// only in memory (never written to the DOM) so triggerLambda() can reach the
// Lambda directly from the browser -- no route through this server, no AWS
// credential on this page.
let lambdaDemo = null;

// --- what the evidence pane is showing ---------------------------------------
//
// ONE SURFACE, AND IN THIS CONSOLE ONE SOURCE: the agent run. The renderer
// below can also draw a sweep report -- phases over several targets, which
// needs the width this pane has and is unreadable in a narrow rail -- and
// `source` selects between the two. Nothing here configures a second source,
// so the selector stays empty and the agent run is what is drawn.
let source = 'agent';
let track = 'all';
// The run's events are KEPT, not just drawn. Switching to a claimant mid-run
// and back must not lose what the agent said, and the stream cannot be
// replayed -- so the page holds the only copy.
const agentEvents = [];
// name -> the last report that function returned, so a sweep stays readable
// after you look at something else.
const reports = new Map();
const fnLabels = new Map();

// crypto.randomUUID() exists only in a SECURE CONTEXT (https, or
// http://localhost). This console is served over plain HTTP on a public
// address, so the browser does not expose it and the call throws before the
// fetch is made: the sweep failed with "crypto.randomUUID is not a function"
// and nothing ever reached the function. crypto.getRandomValues() carries no
// such restriction, so mint the v4 here when randomUUID is missing. Keeping
// randomUUID when it IS available matters - served from localhost or behind
// TLS this stays the platform implementation.
function newRunId() {
  if (typeof crypto.randomUUID === 'function') return crypto.randomUUID();
  const b = crypto.getRandomValues(new Uint8Array(16));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  const h = Array.from(b, x => x.toString(16).padStart(2, '0')).join('');
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-` +
         `${h.slice(16, 20)}-${h.slice(20)}`;
}

// Base64 in, text out - and the original back if it was never base64. A
// brief typed by hand into the environment must still render, so this
// cannot be a decode that throws or mangles: it decodes only when the
// result round-trips, which plain prose with spaces and newlines never
// does.
function decodeBrief(value) {
  const s = (value || '').trim();
  if (!s || !/^[A-Za-z0-9+/=]+$/.test(s)) return value || '';
  try {
    const out = atob(s);
    return btoa(out) === s.replace(/=+$/, (m) => m) ? out : value;
  } catch (err) {
    return value;
  }
}

async function boot() {
  try {
    const cfgResp = await fetch('/api/config');
    if (!cfgResp.ok) throw new Error(`/api/config failed (${cfgResp.status})`);
    const cfg = await cfgResp.json();
    // The brief may arrive base64'd. It has to: systemd's EnvironmentFile
    // gives a variable one line and honours no escapes in it, so a
    // multi-line brief shipped raw loses every newline. Plain text is still
    // accepted, for an operator who sets the variable by hand.
    $('prompt').value = decodeBrief(cfg.default_prompt);
    $('estate').textContent = cfg.estate;
    // By design: displayed on every run, never inferred, never hidden.
    $('grade').textContent = cfg.grade;

    // Shown only when the server actually read them off IMDS. Same shape as
    // the Lambda panel below: {} means "not on EC2", which is a laptop and not
    // a fault, so the row stays hidden rather than printing "unknown".
    // The IP is rendered even if the id is missing -- it is the one that
    // explains the attribution grade beside it, so a partial read should not
    // cost the field that matters.
    const inst = cfg.instance || {};
    if (inst.private_ipv4 || inst.instance_id) {
      $('instance-ip').textContent = inst.private_ipv4 || '';
      $('instance-id').textContent = inst.instance_id || '';
      $('instance-row').hidden = false;
    }

    // NOTHING HERE READS /api/config's lambda_demo OR lambda_fns, because the
    // panel that drew them is not part of this console. The server still
    // reports both, and the renderers and the DOM wiring for them are still in
    // the tree, so bringing them back is a question of markup rather than of
    // protocol -- but with no markup to fill, reading them would be a null
    // dereference waiting for the first deployment that configured one.
    renderSources();

    const fwResp = await fetch('/api/frameworks');
    if (!fwResp.ok) throw new Error(`/api/frameworks failed (${fwResp.status})`);
    const fw = await fwResp.json();
    $('framework').innerHTML = fw.map(f => `<option value="${f.name}">${f.label}</option>`).join('');
    fw.forEach(f => { if (f.caveat) caveats[f.name] = f.caveat; });
    showCaveat();
    draw();
  } catch (err) {
    // A silent failure here left the user staring at an empty dropdown with
    // no explanation. Say what happened, where they can see it.
    line({type: 'error', message: `could not load the page: ${err.message}`});
  }
}
const caveats = {};
function showCaveat() {
  const c = caveats[$('framework').value];
  $('caveat-text').textContent = c || '';
  $('caveat').hidden = !c;
}

// --- the source tabs ----------------------------------------------------------
function renderSources() {
  const host = $('sources');
  host.innerHTML = '';
  const tabs = [['agent', 'Agent run']];
  for (const [name, label] of fnLabels) tabs.push([name, label]);
  // With nothing else to switch to there is nothing to choose, and a lone tab
  // reading "Agent run" is a control that does nothing.
  if (tabs.length < 2) return;
  for (const [key, label] of tabs) {
    const b = document.createElement('button');
    b.className = 'chip';
    b.setAttribute('aria-pressed', String(key === source));
    b.textContent = label;
    b.onclick = () => { source = key; draw(); };
    host.appendChild(b);
  }
}

// --- drawing the evidence pane -------------------------------------------------
function draw() {
  renderSources();
  $('tracks').hidden = source !== 'agent';
  if (source === 'agent') { drawAgent(); } else { drawReport(source); }
}

function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

// A TOOL CALL AND ITS RESULT ARE ONE EVENT TO A READER. The old page rendered
// them as two consecutive monospace lines distinguished only by colour, so the
// single most important fact -- did this one work -- was a hue on a line that
// looked like every other line. The text of both still comes from render.js,
// which is the module that stops an event body reaching the page.
function drawAgent() {
  const host = $('transcript');
  host.innerHTML = '';
  const showSay = track === 'all' || track === 'say';
  const showCall = track === 'all' || track === 'call';

  if (!agentEvents.length) {
    const d = el('div', 'nothing');
    d.appendChild(el('strong', '', 'Nothing dialled yet'));
    d.appendChild(document.createTextNode(
      'Each call the agent makes appears here as it happens, with what answered '
      + 'and how long it took — and, on a framework that streams it, what the '
      + 'agent said between them.'));
    host.appendChild(d);
    $('progress').textContent = '';
    return;
  }

  let pending = null;
  let calls = 0, results = 0, said = 0;
  for (const ev of agentEvents) {
    const { className, text } = renderEvent(ev);
    if (ev.type === 'tool_call') {
      calls += 1;
      if (!showCall) { pending = null; continue; }
      const row = el('div', 'ev call live');
      row.appendChild(el('span', 'what', text));
      row.appendChild(el('span', 'verdict', 'dialling…'));
      row.appendChild(el('span', 'said', ''));
      host.appendChild(row);
      pending = row;
    } else if (ev.type === 'tool_result') {
      results += 1;
      if (!showCall) continue;
      // A result with no call before it is still evidence -- it becomes its own
      // row rather than being dropped because the pairing did not line up.
      const row = pending || host.appendChild(el('div', 'ev call'));
      row.className = `ev call ${ev.ok ? 'ok' : 'refused'}`;
      if (!pending) row.appendChild(el('span', 'what', ''));
      let verdict = row.querySelector('.verdict');
      if (!verdict) { verdict = el('span', 'verdict', ''); row.appendChild(verdict); }
      verdict.textContent = ev.ok ? 'answered' : 'no answer';
      let said_ = row.querySelector('.said');
      if (!said_) { said_ = el('span', 'said', ''); row.appendChild(said_); }
      said_.textContent = text;
      pending = null;
    } else {
      if (ev.type === 'text') { said += 1; if (!showSay) continue; }
      if (ev.type !== 'text' && !showCall) continue;
      host.appendChild(el('div', `ev ${className.replace(/^ev /, '')}`, text));
    }
  }

  // The agent between blocks: a dial is open, or the model is producing the
  // next thing to say. Only while a run is actually in flight.
  if (es && showSay) {
    const th = el('div', 'thinking');
    th.appendChild(el('em', '', pending ? 'dialling' : 'thinking'));
    host.appendChild(th);
  }
  $('progress').textContent = `${results}/${calls} checks · ${said} said`;
  if (es) host.scrollTop = host.scrollHeight;
}

// A sweep report, drawn from the shapes sweep_report.js returns. Everything
// here is layout: the join, the grading and the three-state verdict all live
// in that module, where they are exercised under node.
function drawReport(name) {
  const host = $('transcript');
  host.innerHTML = '';
  const report = reports.get(name);
  if (!report) {
    const d = el('div', 'nothing');
    d.appendChild(el('strong', '', 'No sweep yet'));
    d.appendChild(document.createTextNode(
      "Type targets in this claimant's panel and run it; the report lands here."));
    host.appendChild(d);
    $('progress').textContent = '';
    return;
  }
  if (report.failure) {
    // THE FUNCTION'S OWN REFUSAL, shown verbatim. It names the line it could
    // not read and what it expected there -- this page has no target parser of
    // its own precisely so there is one answer to "what is wrong with line 3".
    host.appendChild(el('div', 'ev-error', report.failure));
    $('progress').textContent = '';
    return;
  }

  // THE VERDICT LEADS. It sat under every row in the old panel, below two
  // caveat boxes, so the one line that says whether the run proved anything
  // was the last thing on screen -- and with twenty-four rows it was off it.
  // Putting it first was the whole point of reviewing this page; drawing it
  // last here would have repeated the thing being fixed.
  const v = verdictOfReport(report);
  const tone = v.tone === 'ok' ? 'verdict-ok' : v.tone === 'bad' ? 'verdict-bad' : 'verdict-none';

  const session = sessionOf(report);
  const sess = el('div', 'sess');
  const vd = el('div');
  vd.appendChild(el('span', 'label', 'Verdict'));
  vd.appendChild(el('span', `v ${tone}`, v.text));
  sess.appendChild(vd);
  for (const fact of session.facts) {
    const d = el('div');
    d.appendChild(el('span', 'label', fact.label));
    d.appendChild(el('span', `v ${fact.tone}`.trim(), fact.value));
    sess.appendChild(d);
  }
  host.appendChild(sess);

  if (!session.held) {
    const w = el('div', 'unwired');
    w.appendChild(el('b', '', 'No lease was held, so the leased phase measured nothing. '));
    w.appendChild(document.createTextNode(
      'The holder never started'
      + (session.startError ? ` (${session.startError})` : '')
      + ', so the engine reported "no session" for each target rather than '
      + 'dialling it. Those rows are not the estate refusing anything. The '
      + 'outer phases are still real observations.'));
    host.appendChild(w);
  }

  for (const phase of phasesOf(report)) {
    const g = el('div', `phase ${phase.key}`.trim());
    g.appendChild(el('span', 'label', phase.title));
    for (const r of phase.rows) {
      const row = el('div', `srow ${r.agree === true ? 'held' : r.agree === false ? 'broke' : ''}`.trim());
      row.appendChild(el('span', 't',
        r.target + (r.expected ? `  · expected ${r.expected}` : '')));
      row.appendChild(el('span', `o o-${r.outcome}`, r.outcome));
      // `local` was never dialled and `error` never opened a socket, so neither
      // carries a duration -- see sweep_report.js.
      row.appendChild(el('span', 'm', r.ms === null ? '—' : `${r.ms} ms`));
      row.appendChild(el('span', 'd', r.detail));
      g.appendChild(row);
    }
    host.appendChild(g);
  }

  const counts = countsOf(report);
  $('progress').textContent = `${counts.dials} dials · ${counts.graded} graded`;
}

function line(ev) {
  agentEvents.push(ev);
  // An event that arrives while a claimant's report is on screen is kept and
  // drawn when you switch back -- it is not lost and does not yank the pane.
  if (source === 'agent') drawAgent();
}

function setRunning(running) {
  document.body.classList.toggle('running', running);
  $('go').disabled = running;
  $('cancel').disabled = !running;
}
// A non-OK response is NOT guaranteed to be JSON. A broken adapter manifest
// used to return a plain-text 500, `r.json()` on it rejected, and the
// unhandled rejection left the Run button doing nothing at all with nothing on
// screen. The server now answers that case as JSON too, but the page must not
// depend on it: read the body once as text and only then look for a detail in
// it.
async function errorDetail(r) {
  const body = await r.text();
  try {
    return JSON.parse(body).detail || body;
  } catch (err) {
    return body || `HTTP ${r.status}`;
  }
}

async function run() {
  agentEvents.length = 0;
  source = 'agent';
  draw();
  let r;
  try {
    r = await fetch('/api/runs', {method: 'POST',
      headers: {'content-type': 'application/json'},
      body: JSON.stringify({prompt: $('prompt').value, framework: $('framework').value})});
  } catch (err) {
    // The fetch itself failed (server down, laptop off the network). Same
    // reasoning as the non-JSON body above: an unhandled rejection here is a
    // button that silently does nothing.
    line({type: 'error', message: `could not start the run: ${err.message}`});
    return;
  }
  if (!r.ok) { line({type: 'error', message: await errorDetail(r)}); return; }
  runId = (await r.json()).run_id;
  es = new EventSource(`/api/runs/${runId}/events`);
  es.onmessage = (m) => { const ev = JSON.parse(m.data); line(ev);
    if (ev.type === 'done' || ev.type === 'error') stop(); };
  // A genuine network drop (not the clean done/error close above, which
  // already calls stop() and es.close() before this could fire) otherwise
  // left body.running stuck and the page showing nothing.
  es.onerror = () => {
    if (!es) return;
    // A stream that ended because we asked for the run to be killed is not a
    // lost connection -- see `cancelling`.
    if (!cancelling) line({type: 'error', message: 'lost connection to the agent'});
    stop();
  };
  setRunning(true);
  draw();
}
function stop() {
  if (es) { es.close(); es = null; }
  setRunning(false);
  // Redrawn so the thinking indicator goes with the stream that justified it.
  if (source === 'agent') drawAgent();
}

// THE CANCEL BUTTON TELLS THE SERVER, not just this tab. Closing the
// EventSource cannot stop a hung agent: the backend relays a synchronous
// generator from a worker thread blocked on the adapter's stdout, so a
// disconnect is noticed only when the adapter next writes, or at the 180s
// watchdog -- while this page has already said the run stopped. Cancel exists
// for the agent that emits nothing, so the POST goes FIRST and the stream is
// closed only after the server has confirmed it killed the process group.
async function cancelRun() {
  const id = runId;
  cancelling = true;
  $('cancel').disabled = true;          // no second press while this is in flight
  try {
    if (id) {
      const r = await fetch(`/api/runs/${id}/cancel`, {method: 'POST'});
      // A 404 means the run had already ended -- the button was pressed as the
      // last event landed. Not worth an error line; anything else is.
      if (!r.ok && r.status !== 404) {
        line({type: 'error', message: `could not cancel the run: ${await errorDetail(r)}`});
      } else if (r.ok) {
        // SAID ONLY AFTER THE SERVER CONFIRMS IT. A hung agent emits nothing,
        // so without this the transcript simply stops and the operator is back
        // to guessing whether the button did anything -- which is the failure
        // this route was added to end, in a quieter form.
        line({type: 'text', text: 'run cancelled · the adapter’s process group was killed'});
      }
    }
  } catch (err) {
    line({type: 'error', message: `could not cancel the run: ${err.message}`});
  } finally {
    stop();
    // Cleared only after stop() has closed the stream: the error event for
    // that close can still be in flight until then.
    cancelling = false;
  }
}

// DOM wiring only. The row content, and the rule that only name/expected/
// outcome ever reach the page, live in eda_render.js's renderEdaSteps() --
// node-testable with no DOM, same split as render.js/renderEvent.
function showEdaSteps(steps) {
  const ol = $('eda-steps');
  ol.innerHTML = '';
  for (const row of renderEdaSteps(steps)) {
    const li = document.createElement('li');
    li.className = row.className;
    li.textContent = row.text;
    ol.appendChild(li);
  }
}

async function triggerLambda() {
  if (!lambdaDemo) return;
  const btn = $('eda-go');
  btn.disabled = true;
  showEdaSteps([]);
  try {
    const r = await fetch(lambdaDemo.url, {
      method: 'POST',
      headers: {'content-type': 'application/json',
                'x-eva-demo-secret': lambdaDemo.secret},
      body: JSON.stringify({run_id: newRunId()}),
    });
    const report = await r.json();
    if (!r.ok) throw new Error(report.error || `Lambda call failed (${r.status})`);
    showEdaSteps(report.steps);
  } catch (err) {
    const li = document.createElement('li');
    li.className = 'step-disagree';
    li.textContent = `trigger failed: ${err.message}`;
    $('eda-steps').appendChild(li);
  } finally {
    btn.disabled = false;
  }
}

// --- the sweep panels --------------------------------------------------------
//
// One panel per configured function, cloned from the <template> in index.html
// so the markup lives with the rest of the markup. The run() below is a
// CLOSURE over one function's config: the url and the secret stay in this
// scope and never reach the DOM, same as lambdaDemo above.
const sweepRuns = [];

function buildSweepPanels(fns) {
  const host = $('sweep-panels');
  const tpl = $('sweep-panel');
  for (const fn of fns) {
    const node = tpl.content.firstElementChild.cloneNode(true);
    const q = (sel) => node.querySelector(sel);
    q('.sweep-label').textContent = fn.label || fn.name;
    q('.profile-tag').textContent = fn.profile || '';
    q('.estate-tag').textContent = fn.estate || '';
    fnLabels.set(fn.name, fn.label || fn.name);
    const ta = q('.sweep-targets');
    const go = q('.sweep-go');
    const count = q('.sweep-count');

    // The button that brings this claimant's report into the evidence pane.
    // Added here rather than in the template because it is only meaningful
    // once a report exists, and it names what it will show.
    const show = document.createElement('button');
    show.className = 'btn-ghost show-report';
    show.hidden = true;
    show.onclick = () => { source = fn.name; draw(); };
    node.appendChild(show);

    // A per-viewer convenience, not state anything depends on: the field is
    // typed by hand, so losing it to a reload is a real annoyance. Wrapped
    // because storage throws in a private window and can come back empty.
    // The deploy prefills this from the plan's own target rows, so a demo
    // starts by pressing Run. A value this viewer typed still wins: the
    // prefill is a starting point, not a reset.
    const key = `eva-sweep-targets:${fn.name}`;
    try { ta.value = localStorage.getItem(key) ?? (fn.targets || ''); }
    catch (err) { ta.value = fn.targets || ''; }

    const refresh = () => {
      const n = countTargets(ta.value);
      go.disabled = n === 0;
      // The cap belongs to the FUNCTION, which refuses rather than truncating,
      // so this is a hint before the round trip and never a second gate -- the
      // number is not repeated here as a constant.
      count.textContent = n === 0 ? 'nothing to sweep yet' : `${n} target(s)`;
      try { localStorage.setItem(key, ta.value); } catch (err) { /* no storage */ }
    };
    ta.oninput = refresh;
    refresh();

    const runSweep = async () => {
      go.disabled = true;
      reports.delete(fn.name);
      source = fn.name;
      draw();
      try {
        const r = await fetch(fn.url, {
          method: 'POST',
          headers: {'content-type': 'application/json', 'x-eva-demo-secret': fn.secret},
          body: JSON.stringify({run_id: newRunId(), targets: ta.value}),
        });
        const report = await r.json();
        // `error` is the function's own refusal; `Message` is AWS's, which is
        // what arrives when the request never reaches the function at all --
        // a 403 from the Function URL's auth layer reads as "sweep failed
        // (403)" without it, which sends the reader looking at the sweep.
        if (!r.ok) throw new Error(report.error || report.Message || `sweep failed (${r.status})`);
        reports.set(fn.name, report);
        const v = verdictOfReport(report);
        show.textContent = `last run: ${v.text}`;
        show.hidden = false;
      } catch (err) {
        reports.set(fn.name, {failure: err.message});
        show.textContent = 'last run: refused';
        show.hidden = false;
      } finally {
        refresh();
        if (source === fn.name) draw();
      }
    };
    go.onclick = runSweep;
    sweepRuns.push(runSweep);
    host.appendChild(node);
  }
  $('sweeps').hidden = false;
  // "Run both" is only meaningful with more than one, and the label would be
  // wrong with three -- so it appears when there are at least two and says
  // how many it will run.
  if (sweepRuns.length > 1) {
    const all = $('sweep-all');
    all.textContent = `Run all ${sweepRuns.length}`;
    all.onclick = async () => {
      all.disabled = true;
      // IN PARALLEL, and allSettled rather than all: one function refusing a
      // target line must not leave the other panel blank, which is exactly
      // the comparison the two are here to make.
      try { await Promise.allSettled(sweepRuns.map(f => f())); }
      finally { all.disabled = false; }
    };
    $('sweeps-actions').hidden = false;
  }
}

document.querySelectorAll('[data-track]').forEach((b) => {
  b.onclick = () => {
    track = b.dataset.track;
    document.querySelectorAll('[data-track]').forEach((x) =>
      x.setAttribute('aria-pressed', String(x === b)));
    draw();
  };
});

$('go').onclick = run;
$('cancel').onclick = cancelRun;   // see cancelRun: closing the stream is not enough
$('framework').onchange = showCaveat;
setRunning(false);
boot();
