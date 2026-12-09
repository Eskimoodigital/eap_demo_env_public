// Pure event-to-line rendering, split out of app.js so it can be exercised
// directly by a test without a DOM (the console's own test suite runs it
// under node). No fetch, no EventSource, no document -- just ev in,
// {className, text} out.
//
// NO EVENT BODY EVER REACHES THIS PAGE, and this is the one place that rule
// is written down. The obvious fallback breaks it: `ev.text || ev.summary ||
// ev.detail || ev.message || JSON.stringify(ev)` prints the whole event for
// any type carrying none of the first four fields, and an `enrolment` event is
// exactly that -- it carries `grade` and an identifier (the backend's run id)
// -- so the identifier would arrive in the transcript with it. On a single
// shared address the record is cohort grade, and showing a per-session
// identifier implies a resolution the record does not have. So every event
// type the backend defines (see server/events.py) is handled explicitly, and
// the fallback for anything else shows only the event's `type` and never its
// body: a future event shape cannot reopen this by accident.
function renderEvent(ev) {
  const classes = ["ev", "ev-" + ev.type];
  if (ev.type === "tool_result") classes.push(ev.ok ? "ok" : "refused");

  let text;
  switch (ev.type) {
    case "enrolment":
      // The grade, and nothing else the event carries -- see module comment.
      text = `session enrolled · ${ev.grade} grade`;
      break;
    case "tool_call":
      text = ev.summary;
      break;
    case "tool_result":
      text = ev.detail;
      break;
    case "text":
      text = ev.text;
      break;
    case "done":
      text = "run complete";
      break;
    case "error":
      text = ev.message;
      break;
    default:
      // An event type we don't otherwise recognise: name the type, not the
      // body -- see the rule at the head of this file.
      text = String(ev.type);
  }
  return { className: classes.join(" "), text };
}

if (typeof module !== "undefined" && module.exports) {
  module.exports = { renderEvent };
}
