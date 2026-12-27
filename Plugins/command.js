// "Command" plugin: quick commands and background services.
//
// Quick command (run): run it and show the result:
//   { "command": "brew update" }
//   { "command": { "run": ["just", "bundle"], "cwd": "~/proj", "after": "stay" } }
//
// Background service (service): a toggle; a press starts it, another press stops it.
// Like systemd: you can set a stop command (stop; otherwise the process gets a signal)
// and a status check (status: exit code 0 = running), for services that daemonize themselves.
//   { "command": {
//     "service": ["ssh", "-N", "-o", "ExitOnForwardFailure=yes", "-L", "5432:db.internal:5432", "bastion"] } }
//   { "command": {
//     "service": "kubectl port-forward --context prod -n monitoring svc/grafana 3000:80" } }
//   { "command": { "service": ["caffeinate", "-d"] } }
//   { "command": { "cwd": "~/proj",
//     "service": "docker compose up -d", "stop": "docker compose down", "status": "docker compose ps -q | grep -q ." } }
//
// Title and icon via style: { "style": { "title": "prod DB", "action": { "command": … } } }.
// A string runs via /bin/sh -c, an array runs directly. Programs are searched in PATH, Homebrew
// and ~/.local/bin. Background processes are terminated when SquareMenu quits.

const GREEN = "#1F7A4D";
const RED = "#7A2E2E";
const STOP_GRACE_MS = 3000;

function argv(c) {
  if (Array.isArray(c)) {
    if (!c.length) throw new Error("empty command");
    return { cmd: String(c[0]), args: c.slice(1).map(String), text: c.join(" ") };
  }
  if (typeof c === "string" && c.trim()) return { cmd: "/bin/sh", args: ["-c", c], text: c };
  throw new Error("a command is a string or an array");
}

function lastLine(text) {
  const lines = String(text || "").split("\n").map((l) => l.trim()).filter(Boolean);
  return lines.length ? lines[lines.length - 1] : "";
}

function opts(p) {
  const mode = p.service != null ? "service" : p.run != null ? "run" : null;
  if (!mode) throw new Error("run (quick command) or service (background service) is required");
  const main = argv(mode === "service" ? p.service : p.run);
  const o = {
    mode, title: main.text, main,
    stop: p.stop != null ? argv(p.stop) : null,
    status: p.status != null ? argv(p.status) : null,
    cwd: p.cwd, env: p.env,
    after: p.after || "close",
    notify: p.notify !== false,
  };
  o.tag = "command:" + JSON.stringify([mode, main, o.cwd || ""]);
  return o;
}

const procOpts = (o, extra) => ({ cwd: o.cwd, env: o.env, ...extra });
const current = (o) => {
  const id = sm.proc.find(o.tag);
  return id != null ? { id, st: sm.proc.status(id) } : null;
};

// --- quick command -------------------------------------------------------------------

function runView(o) {
  const c = current(o);
  const base = { title: o.title, data: o };
  if (c && c.st.running) {
    return { ...base, subtitle: `running… ${Math.round(c.st.uptime)} s`, icon: { symbol: "hourglass", color: "#F6C453" }, refresh: 500 };
  }
  if (c && c.st.exitCode === 0) {
    return { ...base, subtitle: lastLine(c.st.output) || "done", subtitleColor: "#4FD8B8", icon: { symbol: "checkmark.circle.fill", color: "#4FD8B8" } };
  }
  if (c && c.st.exitCode != null) {
    return { ...base, subtitle: lastLine(c.st.output) || `code ${c.st.exitCode}`, subtitleColor: "#FF8F80",
      icon: { symbol: "xmark.octagon.fill", color: "#FF8F80" } };
  }
  return { ...base, subtitle: o.main.text, icon: { symbol: "terminal", color: "#B8A6F7" } };
}

// Notify about the result when the command finishes (the menu may be closed by then).
async function watch(o, id) {
  while (!(await sm.proc.wait(id, 60000))) { /* keep waiting */ }
  const st = sm.proc.status(id);
  if (!st || !o.notify) return;
  if (st.exitCode !== 0) sm.notify(`✗ ${o.title}`, lastLine(st.output) || `code ${st.exitCode}`);
  else if (st.uptime > 5) sm.notify(`✓ ${o.title}`, lastLine(st.output) || "done");
}

function runActivate(o) {
  const c = current(o);
  if (c && c.st.running) return { after: "stay", tile: runView(o) };
  const id = sm.proc.spawn(o.main.cmd, o.main.args, procOpts(o, { tag: o.tag }));
  watch(o, id);
  return { after: o.after, tile: runView(o) };
}

// --- background service --------------------------------------------------------------

async function isRunning(o) {
  if (o.status) {
    const r = await sm.proc.run(o.status.cmd, o.status.args, procOpts(o, { timeout: 5000 }));
    return r.code === 0;
  }
  const c = current(o);
  return !!(c && c.st.running);
}

async function serviceView(o, stoppedByUser) {
  const base = { title: o.title, data: o };
  if (await isRunning(o)) {
    return { ...base, tint: GREEN, subtitle: o.main.text, subtitleColor: "#D7F2E1",
      icon: { symbol: "play.circle.fill", color: "#FFFFFF" }, refresh: 2000 };
  }
  const c = current(o);
  if (!stoppedByUser && c && c.st.exitCode != null && c.st.exitCode !== 0) {
    return { ...base, tint: RED, subtitle: lastLine(c.st.output) || `code ${c.st.exitCode}`, subtitleColor: "#FFD9D4",
      icon: { symbol: "exclamationmark.triangle.fill", color: "#FFD54A" }, refresh: 10000 };
  }
  return { ...base, subtitle: "stopped", icon: { symbol: "stop.circle", color: "#A9A3D6" }, refresh: 10000 };
}

async function stopService(o) {
  const c = current(o);
  if (o.stop) {
    const r = await sm.proc.run(o.stop.cmd, o.stop.args, procOpts(o, { timeout: 30000 }));
    if (r.code !== 0) sm.log(`${o.title}: stop: code ${r.code}: ${lastLine(r.stderr)}`);
    // Like systemd: whatever is left after ExecStop gets a signal.
    if (c && c.st.running && !(await sm.proc.wait(c.id, STOP_GRACE_MS))) sm.proc.kill(c.id);
  } else if (c && c.st.running) {
    sm.proc.kill(c.id);
  }
}

async function serviceActivate(o) {
  if (await isRunning(o)) {
    await stopService(o);
    return { after: "stay", tile: await serviceView(o, true) };
  }
  try {
    sm.proc.spawn(o.main.cmd, o.main.args, procOpts(o, { tag: o.tag }));
  } catch (e) {
    return { after: "stay", tile: { title: o.title, data: o, tint: RED, subtitle: String(e.message || e),
      subtitleColor: "#FFD9D4", icon: { symbol: "exclamationmark.triangle.fill", color: "#FFD54A" } } };
  }
  // Errors (wrong host, busy port) usually show up right away.
  await sm.sleep(800);
  return { after: "stay", tile: await serviceView(o, false) };
}

// --- plugin --------------------------------------------------------------------------

const commandSchema = { type: ["string", "array"], items: { type: "string" } };

plugin({
  description: "Command: quick (run) or a background service toggle (service, stop, status)",
  params: { anyOf: [{ type: "string", description: "Quick command (via sh -c)" }, { type: "array", items: { type: "string" }, description: "Quick command (argument array)" }, {
    type: "object",
    additionalProperties: false,
    properties: {
      run: { ...commandSchema, description: "Quick command: a string (via sh -c) or an array" },
      service: { ...commandSchema, description: "Background service: a press starts/stops it" },
      stop: { ...commandSchema, description: "Service stop command (otherwise SIGTERM)" },
      status: { ...commandSchema, description: "Check whether the service is running (exit code 0 = running)" },
      cwd: { type: "string", description: "Working folder" },
      env: { type: "object", additionalProperties: { type: "string" }, description: "Environment variables" },
      after: { enum: ["close", "stay", "back"], default: "close", description: "What to do with the menu after running a quick command" },
      notify: { type: "boolean", default: true, description: "Notify about the quick command result" },
    },
  }] },

  tile(p) {
    if (typeof p === "string" || Array.isArray(p)) p = { run: p };
    p = p && typeof p === "object" && !Array.isArray(p) ? p : {};
    const o = opts(p);
    return o.mode === "run" ? runView(o) : serviceView(o, false);
  },

  update(o) {
    return o.mode === "run" ? runView(o) : serviceView(o, false);
  },

  activate(o) {
    return o.mode === "run" ? runActivate(o) : serviceActivate(o);
  },
});
