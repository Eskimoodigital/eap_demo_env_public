// Pure step-to-row rendering for the Event Driven Architecture panel, split
// out of app.js so it can be exercised directly by a test without a DOM (the
// console's own test suite runs it under node) -- the same pattern as
// render.js, and extracted for the same reason: a renderer reachable only
// through the page is one whose output gets checked by reading markup. The
// rule it has to honour is at the head of render.js. No fetch, no document --
// just steps in, [{className, text}] out.
//
// The same exposure shape is possible here: a step object comes back from a
// Lambda this browser calls directly, over a network this page does not
// control. So this reads ONLY `name`, `expected` and `outcome` off each step
// -- nothing else on the object, however it got there, ever reaches the
// page -- and a step that is not a well-formed object renders a fixed
// string, never `JSON.stringify(step)`. That fallback is exactly the shape
// of the bug render.js was extracted to stop repeating.
function renderEdaStep(step) {
  if (step === null || typeof step !== "object" || Array.isArray(step)) {
    // Not a well-formed step object. NEVER JSON.stringify(step) here -- see
    // module header. A malformed step says so and nothing more.
    return { className: "step-disagree", text: "malformed step" };
  }
  const name = typeof step.name === "string" ? step.name : "";
  const expected = typeof step.expected === "string" ? step.expected : "";
  const outcome = typeof step.outcome === "string" ? step.outcome : "";
  // AN UNSTATED EXPECTATION IS NOT A DISAGREEMENT. The sweep's target field
  // ships EMPTY and `expected` is optional in it, so typing a target without
  // predicting its outcome -- "show me what happens" -- is the common mode.
  // With only two classes this rendered red, which reads as a failure of the
  // estate rather than as a row nobody made a claim about. The row also drops
  // the "expected , observed" phrasing, which was the other half of the lie.
  //
  // `outcome === ""` is NOT neutral: a row with neither a prediction nor an
  // observation is unreportable, and saying nothing about it in grey would
  // hide it. It stays a disagreement.
  if (expected === "" && outcome !== "") {
    return { className: "step-neutral", text: `${name}: observed ${outcome}` };
  }
  // A SKIP NEVER AGREES, WHATEVER WAS EXPECTED OF IT. Both engines record a
  // step they ran out of deadline for as outcome `skipped` (each in
  // its own source) and both count it as a failure -- `skipped` is also a
  // typeable expectation in the sweep's target field, which is exactly the
  // input that would otherwise paint a green row for a step that never ran.
  // Without this the page said `expected skipped, observed skipped` in green
  // while the report's own verdict said fail.
  const agree = outcome !== "" && outcome !== "skipped" && outcome === expected;
  return {
    className: agree ? "step-agree" : "step-disagree",
    text: `${name}: expected ${expected}, observed ${outcome}`,
  };
}

// `steps` absent, null, or not an array all degrade to no rows rather than
// throwing or rendering anything about the shape that arrived.
function renderEdaSteps(steps) {
  if (!Array.isArray(steps)) return [];
  return steps.map(renderEdaStep);
}

if (typeof module !== "undefined" && module.exports) {
  module.exports = { renderEdaSteps, renderEdaStep };
}
