// Collapsing a side pane, so a demo can put the evidence column on its own
// without closing the page or resizing the window.
//
// WHY NOT THE EVIDENCE PANE. It is the one every demo is actually about: it is
// where a run's transcript and a report's phases appear, and it is the only
// pane whose content cannot be described in a sentence from memory. The Brief
// beside it is a prompt the presenter wrote, worth hiding once it has been
// read out and never worth hiding the evidence for. So the evidence pane has
// no toggle -- not a disabled one, none -- because a control that is always
// refused is worse than an absent one.
//
// THE MECHANISM KNOWS TWO SIDES AND THIS PAGE USES ONE, which is deliberate
// rather than left over: a side with no pane resolves to no button, the loop
// below skips it, and whatever layout a page does have is the layout it gets.
//
// WHY A RAIL AND NOT display:none. A collapsed pane keeps a 46px rail carrying
// its name and its chevron. A pane that disappeared completely would be
// reopened by a keyboard shortcut or a menu, and a presenter in front of an
// audience will not reach for either. The way back has to be visible from
// across a room.
//
// THE STATE IS PER BROWSER, NOT PER ESTATE. It is remembered in localStorage
// so a reload mid-demo does not reset the layout, and every access is wrapped:
// a private window, blocked site data or a file:// origin all throw on read,
// and a layout preference is never worth a broken page. With storage
// unavailable the panes simply open each time, which is the old behaviour.

const PANES_KEY = "eva.panes.shut";
const SIDES = ["left", "right"];

// THE CHEVRON IS ONE GLYPH, ROTATED BY CSS, and the JS never touches it.
// It was two glyphs picked here per side, which was wrong twice over: stacked
// under 1100px both panes are full-width rows, so "points left" and "points
// right" stop meaning anything and the same arrow appeared for "collapse" and
// for "show"; and a glyph set here is a second copy of a state the attributes
// already carry, free to disagree with them. Direction is a presentation
// question, so the stylesheet answers it -- see the .chev rules, which rotate
// toward the edge when open and give the stacked layout a downward caret.

function labelFor(name, shut) {
  return `${shut ? "Show" : "Collapse"} ${name}`;
}

// The stored value, defended against anything that is not the shape we wrote:
// a stale key from an older build, a hand-edited value, or a quota error.
function readShut(storage) {
  try {
    const raw = storage && storage.getItem(PANES_KEY);
    if (!raw) return { left: false, right: false };
    const got = JSON.parse(raw);
    return { left: got.left === true, right: got.right === true };
  } catch (err) {
    return { left: false, right: false };
  }
}

function writeShut(storage, shut) {
  try {
    storage.setItem(PANES_KEY, JSON.stringify({ left: !!shut.left, right: !!shut.right }));
  } catch (err) {
    /* A preference that cannot be saved is still a preference that works now. */
  }
}

// Typing must never trigger a shortcut: the Brief is a textarea a presenter
// edits live, and "[" is a character someone will type into it.
function isTyping(el) {
  if (!el) return false;
  if (el.isContentEditable) return true;
  const tag = (el.tagName || "").toLowerCase();
  return tag === "input" || tag === "textarea" || tag === "select";
}

function wirePanes(doc, storage) {
  const panes = doc.querySelector(".panes");
  if (!panes) return null;
  const toggles = Array.from(doc.querySelectorAll(".pane-toggle"));
  if (!toggles.length) return null;

  const shut = readShut(storage);

  function apply() {
    SIDES.forEach((side) => {
      const btn = toggles.find((b) => b.dataset.side === side);
      if (!btn) return;
      const pane = doc.getElementById(btn.getAttribute("aria-controls"));
      const isShut = !!shut[side];
      if (pane) pane.setAttribute("data-shut", isShut ? "yes" : "no");
      // The grid reads these attributes; absent means open, so a page whose
      // JS never ran gets the plain two-column grid.
      if (isShut) panes.setAttribute(`data-${side}`, "shut");
      else panes.removeAttribute(`data-${side}`);
      btn.setAttribute("aria-expanded", isShut ? "false" : "true");
      const name = pane && pane.querySelector("h2") ? pane.querySelector("h2").textContent : side;
      const vh = btn.querySelector(".vh");
      if (vh) vh.textContent = labelFor(name, isShut);
      btn.setAttribute("title", labelFor(name, isShut));
    });
  }

  function toggle(side) {
    shut[side] = !shut[side];
    apply();
    writeShut(storage, shut);
  }

  toggles.forEach((btn) => {
    btn.addEventListener("click", (ev) => {
      ev.stopPropagation();
      toggle(btn.dataset.side);
    });
    // The whole rail reopens the pane, not just the button on it. Only while
    // shut: an open pane's header holds the title and must stay inert, or
    // selecting the heading text would close the pane under the cursor.
    const pane = doc.getElementById(btn.getAttribute("aria-controls"));
    const head = pane && pane.querySelector("header");
    if (head) {
      head.addEventListener("click", () => {
        if (shut[btn.dataset.side]) toggle(btn.dataset.side);
      });
    }
  });

  doc.addEventListener("keydown", (ev) => {
    if (ev.metaKey || ev.ctrlKey || ev.altKey) return;
    if (isTyping(ev.target)) return;
    if (ev.key === "[") { toggle("left"); ev.preventDefault(); }
    else if (ev.key === "]") { toggle("right"); ev.preventDefault(); }
  });

  apply();
  return { toggle, state: shut };
}

if (typeof module !== "undefined" && module.exports) {
  module.exports = { labelFor, readShut, writeShut, isTyping, wirePanes, PANES_KEY };
}

if (typeof document !== "undefined" && typeof window !== "undefined") {
  const boot = () => wirePanes(document, window.localStorage);
  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", boot);
  } else {
    boot();
  }
}
