// Pure helpers for the sweep panels, split out so they run under node with no
// DOM -- same split as render.js and eda_render.js, and for the same reason.
//
// WHAT IS DELIBERATELY NOT HERE: a target parser. The function owns the only
// one, in the sweep function itself, and a second implementation in this
// file would drift from it -- silently, because the two are tested separately
// and the browser's copy would be the one nobody runs against the estate. So
// the page never tells the operator their line is wrong; it sends the text and
// shows the function's own refusal, which names the line and what it expected.
//
// countTargets exists only to enable the Run button and to hint at the cap. It
// counts LINES, which needs no knowledge of what a target looks like.
function countTargets(text) {
  if (typeof text !== "string") return 0;
  return text.split("\n").map(l => l.trim())
    .filter(l => l !== "" && !l.startsWith("#")).length;
}

// The verdict line under a panel's rows. THREE STATES, NOT TWO: a run where
// nothing was graded is neither a pass nor a failure, and the engine says so
// in a word of its own rather than returning a vacuous pass. The page repeats
// that distinction instead of collapsing it to a colour.
function verdictOf(report) {
  if (report === null || typeof report !== "object") {
    return { className: "verdict-bad", text: "no report" };
  }
  const v = typeof report.verdict === "string" ? report.verdict : "";
  const skipped = Number.isInteger(report.skipped) ? report.skipped : 0;
  const tail = skipped > 0 ? ` · ${skipped} step(s) skipped: the function ran out of deadline` : "";
  if (v === "pass") return { className: "verdict-ok", text: `pass${tail}` };
  if (v === "fail") return { className: "verdict-bad", text: `fail${tail}` };
  if (v === "") return { className: "verdict-bad", text: "the report carried no verdict" };
  // "no expectations stated", and anything else the engine ever adds: shown
  // verbatim and muted. Never recoloured green -- that is the whole point.
  return { className: "verdict-none", text: `${v}${tail}` };
}

if (typeof module !== "undefined" && module.exports) {
  module.exports = { countTargets, verdictOf };
}
