// "Pomodoro" plugin: a work/break timer with notifications.
//
// In the config:
//   { "pomodoro": {} }                                           — folder: the timer + "Start/Pause", "Skip", "Reset"
//   { "pomodoro": { "action": "toggle" } }                       — start / pause with one press
//   { "pomodoro": { "work": 50, "break": 10, "longBreak": 20, "every": 3 } }
//   { "pomodoro": { "action": "reset" } }               — reset
//   { "pomodoro": { "action": "skip" } }               — skip the current phase
//
// The timer runs with the menu closed too; a notification at the end of a phase. After work the break
// starts by itself; after a break the timer waits for a press. All plugin tiles share one state.

const COLORS = { work: "#9C3B32", break: "#1F7A4D", paused: "#5B4BB8" };

const s = {
  phase: "idle",   // idle | work | break
  paused: false,
  endsAt: 0,       // when the phase ends (if not paused)
  left: 0,         // time left while paused, ms
  total: 0,        // phase length, ms
  done: 0,         // finished work intervals
  cfg: { work: 25, break: 5, longBreak: 15, every: 4 },
  timer: null,
};

const minutes = (m) => m * 60 * 1000;

function remaining() {
  if (s.phase === "idle") return 0;
  return s.paused ? s.left : Math.max(0, s.endsAt - Date.now());
}

function clock(ms) {
  const t = Math.ceil(ms / 1000);
  return `${Math.floor(t / 60)}:${String(t % 60).padStart(2, "0")}`;
}

function schedule() {
  if (s.timer) clearTimeout(s.timer);
  s.timer = null;
  if (s.phase !== "idle" && !s.paused) s.timer = setTimeout(finish, remaining() + 50);
}

function start(phase) {
  const c = s.cfg;
  const long = phase === "break" && s.done > 0 && s.done % c.every === 0;
  s.phase = phase;
  s.paused = false;
  s.total = minutes(phase === "work" ? c.work : long ? c.longBreak : c.break);
  s.endsAt = Date.now() + s.total;
  schedule();
}

function finish() {
  if (s.phase === "work") {
    s.done++;
    start("break");
    sm.notify("Pomodoro: break", `Work #${s.done} is done. Break ${Math.round(s.total / 60000)} min.`);
  } else if (s.phase === "break") {
    s.phase = "idle";
    schedule();
    sm.notify("Pomodoro: break is over", "Press the tile to start working.");
  }
}

// Progress bar at the bottom of the tile.
function progress(fraction, color) {
  const w = Math.max(0, Math.min(1, fraction)) * 100;
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100" preserveAspectRatio="none" width="152" height="152">` +
    `<rect x="0" y="96" width="100" height="4" fill="#FFFFFF" fill-opacity="0.15"/>` +
    `<rect x="0" y="96" width="${w.toFixed(2)}" height="4" fill="${color}"/></svg>`;
}

// Folder tile: the same live timer, and inside: "Start/Pause", "Skip", "Reset".
function folderView(o) {
  const t = view({ ...o, action: "toggle" });
  if (s.phase === "idle") t.subtitle = s.done ? `done: ${s.done}` : "timer";
  else if (!s.paused) t.subtitle = s.phase === "work" ? "work" : "break";
  return { ...t, folder: { layout: "grid" }, data: o };
}

function view(o) {
  if (o.action === "folder") return folderView(o);
  const left = remaining();
  const label = "Pomodoro";
  if (o.action === "reset") return { title: "Reset", subtitle: label, icon: { symbol: "arrow.counterclockwise", color: "#B8A6F7" }, data: o };
  if (o.action === "skip") return { title: "Skip", subtitle: s.phase === "idle" ? "—" : s.phase === "work" ? "to break" : "to work",
    icon: { symbol: "forward.end.fill", color: "#B8A6F7" }, data: o, refresh: 1000 };
  if (s.phase === "idle") {
    return { title: label, subtitle: s.done ? `done: ${s.done} · press to start` : "press to start",
      icon: { symbol: "timer", color: "#FF8F80" }, data: o, refresh: 5000 };
  }
  const title = s.phase === "work" ? `Work #${s.done + 1}` : "Break";
  return {
    title,
    subtitle: s.paused ? "paused" : "press to pause",
    subtitleColor: "#F2E6FF",
    icon: { text: clock(left) },
    tint: s.paused ? COLORS.paused : COLORS[s.phase],
    background: { svg: progress(1 - left / s.total, "#FFFFFF") },
    refresh: 1000,
    data: o,
  };
}

plugin({
  description: "Pomodoro: a work/break timer with notifications",
  params: {
    type: "object",
    additionalProperties: false,
    properties: {
      work: { type: "number", default: 25, description: "Work, minutes" },
      break: { type: "number", default: 5, description: "Break, minutes" },
      longBreak: { type: "number", default: 15, description: "Long break, minutes" },
      every: { type: "number", default: 4, description: "Long break after every N work intervals" },
      action: { enum: ["folder", "toggle", "reset", "skip"], default: "folder",
        description: "What the tile does: a folder with actions (default), start/pause, reset, skip phase" },
    },
  },

  tile(p) {
    p = p && typeof p === "object" && !Array.isArray(p) ? p : {};
    for (const k of ["work", "break", "longBreak", "every"]) if (p[k] > 0) s.cfg[k] = p[k];
    // By default a folder with actions; "toggle" means start/pause with one press.
    return view({ action: p.action || "folder" });
  },

  children(o) {
    return [
      { ...view({ action: "toggle" }), slot: 7 },
      { ...view({ action: "skip" }), slot: 8 },
      { ...view({ action: "reset" }), slot: 9 },
    ];
  },

  update(o) {
    return view(o);
  },

  activate(o) {
    if (o.action === "reset") {
      s.phase = "idle";
      s.done = 0;
      schedule();
    } else if (o.action === "skip") {
      if (s.phase !== "idle") finish();
    } else if (s.phase === "idle") {
      start("work");
    } else if (s.paused) {
      s.paused = false;
      s.endsAt = Date.now() + s.left;
      schedule();
    } else {
      s.left = remaining();
      s.paused = true;
      schedule();
    }
    return { after: "stay", tile: view(o) };
  },
});
