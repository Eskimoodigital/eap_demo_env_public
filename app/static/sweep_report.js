// A sweep report, turned into the rows the evidence pane draws. Pure: no
// fetch, no document -- report in, {session, phases, verdict} out, so
// the console's own test suite can run it under node. Same split, and
// the same reason, as render.js and eda_render.js.
//
// WHAT THIS EXISTS TO FIX, all of it data the function already returns:
//
//   1. steps[] and diagnostics[] are PARALLEL ARRAYS keyed by the same name
//      (the sweep function's own report). steps carries name/expected/outcome;
//      ms and detail live only in diagnostics. app.js read steps and never
//      touched diagnostics, so no latency and no reason appeared anywhere on
//      the page. joinRows() is that join.
//
//   2. session{start,end} was returned and never rendered. When the holder
//      cannot reach the beacon no lease opens, so the engine reports
//      "no session: the holder did not start" for the whole leased phase
//      rather than dialling. Without that on screen the page says `fail` over
//      a wall of red and the reader concludes the ESTATE refused, when what
//      happened is that the demo is not wired up yet.
//
//   3. Phase decides the reading, not the outcome token. Outside the lease a
//      timeout is the estate behaving correctly; inside it, it is a path that
//      did not open. The sweep engine itself encodes exactly this.
//
// THE SAME EXPOSURE RULE AS eda_render.js: only named fields are read off the
// objects that arrive, whatever else is on them, and a malformed row renders a
// fixed string rather than JSON.stringify(row) -- which is the rule at the
// head of render.js, for the reason given there.

const OUTER_EXPECTED = "timeout";

const PHASE_TITLES = {
  unleased: "Before the path",
  leased: "While the path exists",
  post: "After it expires",
};
const PHASE_ORDER = ["unleased", "leased", "post"];

function str(v) {
  return typeof v === "string" ? v : "";
}

// `null` means "nothing was claimed, so nothing is graded" -- a third state,
// not a quiet false. Collapsing it is what paints a correct run red.
function met(expected, outcome, phase) {
  if (outcome === "skipped") return false;
  if (outcome === "local") return null;        // declined, never dialled
  if (phase !== "leased") return outcome === OUTER_EXPECTED ? null : false;
  if (!expected) return null;                  // no prediction was made
  return expected === outcome;
}

// diagnostics[] joined onto steps[] by name. A step with no diagnostic is
// still a row -- it loses its timing, not its existence.
function joinRows(report) {
  const steps = Array.isArray(report && report.steps) ? report.steps : [];
  const diags = Array.isArray(report && report.diagnostics) ? report.diagnostics : [];
  const byName = new Map();
  for (const d of diags) {
    if (d === null || typeof d !== "object" || Array.isArray(d)) continue;
    const name = str(d.name);
    if (name) byName.set(name, d);
  }
  return steps.map((s) => {
    if (s === null || typeof s !== "object" || Array.isArray(s)) {
      return { malformed: true, name: "", target: "", phase: "",
               expected: "", outcome: "", ms: null, detail: "malformed step",
               agree: false };
    }
    const name = str(s.name);
    const slash = name.indexOf("/");
    const phase = slash === -1 ? "" : name.slice(0, slash);
    const target = slash === -1 ? name : name.slice(slash + 1);
    const expected = str(s.expected);
    const outcome = str(s.outcome);
    const d = byName.get(name);
    // `local` was never dialled and `error` never opened a socket, so neither
    // gets a duration -- a 0 ms there reads as an instant success.
    const timed = outcome !== "local" && outcome !== "error";
    const ms = (d && typeof d.ms === "number" && timed) ? d.ms : null;
    return { malformed: false, name, target, phase, expected, outcome, ms,
             detail: d ? str(d.detail) : "",
             agree: met(expected, outcome, phase) };
  });
}

// Grouped in the engine's own order, and phases the report does not carry are
// simply absent rather than drawn empty.
function phasesOf(report) {
  const rows = joinRows(report);
  const out = [];
  for (const key of PHASE_ORDER) {
    const mine = rows.filter((r) => r.phase === key);
    if (mine.length) out.push({ key, title: PHASE_TITLES[key], rows: mine });
  }
  const loose = rows.filter((r) => !PHASE_ORDER.includes(r.phase));
  if (loose.length) out.push({ key: "", title: "Ungrouped", rows: loose });
  return out;
}

// The holder, and what its failure means for everything below it.
function sessionOf(report) {
  const s = (report && typeof report.session === "object" && report.session) || {};
  const start = str(s.start) || "not attempted";
  const end = str(s.end) || "not attempted";
  const held = start === "started";
  return {
    held, start, end,
    startError: str(s.start_error),
    facts: [
      { label: "Profile", value: str(report && report.profile), tone: "" },
      { label: "Holder start", value: start, tone: held ? "good" : "bad" },
      { label: "Holder end", value: end, tone: end === "ended" ? "good" : "bad" },
    ],
  };
}

// THREE STATES, NOT TWO. "no expectations stated" is neither a pass nor a
// failure, and with the target field shipping empty it is the common one.
function verdictOfReport(report) {
  if (report === null || typeof report !== "object") {
    return { tone: "bad", text: "no report" };
  }
  const v = str(report.verdict);
  const skipped = Number.isInteger(report.skipped) ? report.skipped : 0;
  const tail = skipped > 0
    ? ` · ${skipped} step(s) skipped: the function ran out of deadline` : "";
  if (v === "pass") return { tone: "ok", text: `pass${tail}` };
  if (v === "fail") return { tone: "bad", text: `fail${tail}` };
  if (v === "") return { tone: "bad", text: "the report carried no verdict" };
  return { tone: "none", text: `${v}${tail}` };
}

function countsOf(report) {
  const rows = joinRows(report);
  return {
    dials: rows.length,
    graded: rows.filter((r) => r.agree !== null).length,
    broke: rows.filter((r) => r.agree === false).length,
  };
}

if (typeof module !== "undefined" && module.exports) {
  module.exports = { met, joinRows, phasesOf, sessionOf, verdictOfReport,
                     countsOf, OUTER_EXPECTED, PHASE_ORDER };
}
