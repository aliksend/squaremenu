// "T3 Code" plugin: extends the T3 Code app menu.
//
//   { "app": "T3 Code (Beta)" }   — the tile is a live thread summary ("active: 3 · working: 1"),
//                                   a press opens the app menu: active threads on the right
//                                   (a press opens the thread), actions from the apps config section.
// The same menu opens with Num5 when T3 is in front.
//
// Settings: "plugins": { "t3": { "projects": ["~/work/api", "…"] } }: only threads of these
// projects (path or id); default: all projects.
//
// Data comes from the T3 CLI (`t3 thread list/show --json`, T3 must be running).
// "Active" means not settled, not snoozed, no subagents,
// like the active list in T3 itself. The CLI has no "list projects" command, so without
// the projects setting project ids are taken from the local T3 database (read-only, one query).

const T3 = sm.path.expand("~/.t3/bin/t3");
const BUNDLE = "com.t3tools.t3code";
const LIMIT = 50;
const DB = sm.path.expand("~/.t3/userdata/statev2.sqlite");
const REFRESH = 5000;
const CACHE_MS = 4000;

async function cli(args) {
  const r = await sm.proc.run(T3, [...args, "--json"], { timeout: 15000 });
  if (r.code !== 0) throw new Error("t3: " + (r.stderr.trim().split("\n").pop() || `code ${r.code}`));
  return JSON.parse(r.stdout);
}

async function projectIds() {
  const projects = sm.config.projects;
  if (projects && projects.length) return projects.map((p) => (p.startsWith("~") ? sm.path.expand(p) : p));
  const r = await sm.proc.run("/usr/bin/sqlite3", ["-readonly", `file:${DB}?mode=ro`,
    "select distinct project_id from orchestration_v2_projection_threads where deleted_at is null and archived_at is null"],
    { timeout: 5000 });
  if (r.code !== 0) throw new Error("failed to get the T3 project list: " + r.stderr.trim());
  return r.stdout.split("\n").map((s) => s.trim()).filter(Boolean);
}

const isActive = (t) => !t.settled && !t.snoozed && t.relationshipToParent !== "subagent";

let cache = null; // { time, promise }

function activeThreads() {
  if (cache && Date.now() - cache.time < CACHE_MS) return cache.promise;
  const promise = (async () => {
    const lists = await Promise.all((await projectIds()).map((p) =>
      cli(["thread", "list", "--project", p]).catch((e) => { sm.log(`project ${p}: ${e.message || e}`); return []; })));
    const active = lists.flat().filter(isActive).sort((a, b) => String(b.updatedAt).localeCompare(String(a.updatedAt)));
    // Branches are only in `thread show`.
    return Promise.all(active.slice(0, LIMIT).map(async (t) => {
      try { const s = await cli(["thread", "show", t.threadId, "--messages", "0"]); return { ...t, branch: (s.thread || s).branch }; }
      catch (e) { return t; }
    }));
  })();
  cache = { time: Date.now(), promise };
  promise.catch(() => { cache = null; });
  return promise;
}

// https://app.t3.codes/threads/<env>/<thread> → t3code://threads/<env>/<thread> (opens the app).
function appLink(t) {
  const m = String(t.link || "").match(/\/threads\/([^/]+)\/([^/?#]+)/);
  return m ? `t3code://threads/${m[1]}/${m[2]}` : t.link;
}

function threadTile(t) {
  const running = t.status === "running";
  const waiting = t.waitingForInput;
  return {
    title: t.title || "Untitled",
    subtitle: [waiting ? "waiting for reply" : running ? "working" : null, t.branch].filter(Boolean).join(" · ") || "T3",
    subtitleColor: waiting ? "#F6C453" : running ? "#4FD8B8" : undefined,
    icon: waiting ? { symbol: "questionmark.bubble.fill", color: "#F6C453" }
        : running ? { symbol: "bolt.horizontal.circle.fill", color: "#4FD8B8" }
        : { symbol: t.branch ? "arrow.triangle.branch" : "text.bubble", color: "#B8A6F7" },
    data: { link: appLink(t) },
  };
}

let lastList = null; // the latest summary, for an instant tile
let lastTime = 0; // when the fetch of lastList started
let lastError = null;
let shown = null; // what the host drew last (see redrawIfChanged)

function summaryTile(list) {
  const running = list.filter((t) => t.status === "running").length;
  const waiting = list.filter((t) => t.waitingForInput).length;
  const parts = [`active: ${list.length}`];
  if (running) parts.push(`working: ${running}`);
  if (waiting) parts.push(`waiting: ${waiting}`);
  return {
    title: "T3",
    subtitle: list.length ? parts.join(" · ") : "no active threads",
    subtitleColor: waiting ? "#F6C453" : running ? "#4FD8B8" : undefined,
    icon: { app: BUNDLE },
    refresh: REFRESH,
  };
}

// The tile from what is known now: the latest summary, the error or "loading…".
function currentTile() {
  if (lastList) return summaryTile(lastList);
  if (lastError) return { title: "T3", subtitle: lastError, subtitleColor: "#FF8F80", icon: { app: BUNDLE }, refresh: 60000 };
  return { title: "T3", subtitle: "loading…", icon: { app: BUNDLE }, refresh: REFRESH };
}

const tileKey = (t) => JSON.stringify([t.title, t.subtitle, t.subtitleColor]);

// Fresh data arrived: ask the host to redraw the tile now, if it would look different.
// The redraw calls appTile again; it gets the same (cached) fetch, so this doesn't loop.
function redrawIfChanged() {
  if (tileKey(currentTile()) !== shown) sm.menu.redraw();
}

plugin({
  description: "T3 Code: a live thread summary on the app tile, active threads in the app menu",
  apps: [BUNDLE],
  settings: {
    type: "object",
    additionalProperties: false,
    properties: {
      projects: { type: "array", items: { type: "string" }, description: "Only threads of these projects: path or id (default: all)" },
    },
  },

  // The { "app": "T3 Code (Beta)" } tile. Doesn't wait for the CLI: the latest summary (or "loading…")
  // right away; fresh data in the background, then sm.menu.redraw() redraws the tile with it.
  // The host also calls appTile every REFRESH while the tile is on screen.
  appTile(app) {
    const fetch = activeThreads();
    const started = cache ? cache.time : Date.now(); // the fetch may have started at an earlier call
    fetch.then((l) => {
      if (started <= lastTime) return; // not newer than what we have
      lastList = l; lastTime = started; lastError = null;
      redrawIfChanged();
    }, (e) => {
      lastList = null; lastError = String(e.message || e); sm.log(lastError);
      redrawIfChanged();
    });
    const t = currentTile();
    shown = tileKey(t);
    return t;
  },

  // The thread list on the right of the app menu; actions live in the apps config section.
  async appList(app, offset, count) {
    const all = await activeThreads();
    return { items: all.slice(offset, offset + count).map(threadTile), hasMore: offset + count < all.length };
  },

  activate(d) {
    sm.open(d.link);
    return "close";
  },
});
