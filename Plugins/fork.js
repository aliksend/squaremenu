// "Fork" plugin: extends the Fork (git client) app menu with its repositories.
//
//   { "app": "Fork" }   — the tile shows the repository count and the latest one; a press opens
//                         the app menu: repositories on the right (recently opened first, then
//                         by name), a press opens the repository.
//                         4 is "Pull": Fork's own Repository → Pull for the repository open
//                         in Fork's active tab (needs the Accessibility permission).
//
// Reads Fork's repository list (~/Library/Application Support/com.DanPristupov.Fork/repositories.toml):
// [[repository]] entries with path and opened (unix time of the last opening). The older
// repositories.json is no longer updated by Fork. The format is not documented: if it changes,
// the tile shows the error. Repositories whose folder no longer exists are listed as Fork lists them.

const BUNDLE = "com.DanPristupov.Fork";
const FILE = "~/Library/Application Support/com.DanPristupov.Fork/repositories.toml";

const home = sm.home;
const tilde = (p) => (p.startsWith(home) ? "~" + p.slice(home.length) : p);
const byName = (a, b) => a.name.localeCompare(b.name, undefined, { sensitivity: "base", numeric: true });
const recentFirst = (a, b) => b.opened - a.opened;

// A TOML value as Fork writes it: a basic "string", a 'literal string' or an integer.
function value(raw) {
  if (raw.startsWith('"')) {
    const m = raw.match(/^"((?:[^"\\]|\\.)*)"/);
    if (!m) return undefined;
    return m[1].replace(/\\(u[0-9a-fA-F]{4}|U[0-9a-fA-F]{8}|.)/g, (_, e) =>
      e.length > 1 ? String.fromCodePoint(parseInt(e.slice(1), 16))
        : ({ n: "\n", t: "\t", r: "\r", b: "\b", f: "\f" })[e] ?? e);
  }
  if (raw.startsWith("'")) {
    const m = raw.match(/^'([^']*)'/);
    return m ? m[1] : undefined;
  }
  const n = raw.match(/^[+-]?\d+/);
  return n ? Number(n[0]) : undefined;
}

// Only what the list needs: the [[repository]] entries (path, opened); everything else is skipped.
function parse(text) {
  const repos = [];
  let cur = null;
  for (const line of text.split("\n")) {
    const l = line.trim();
    if (!l || l.startsWith("#")) continue;
    if (l.startsWith("[")) {
      cur = l === "[[repository]]" ? {} : null;
      if (cur) repos.push(cur);
      continue;
    }
    const m = cur && l.match(/^([A-Za-z0-9_-]+)\s*=\s*(.*)$/);
    if (m) cur[m[1]] = value(m[2]);
  }
  return repos;
}

// Parsed repositories.toml, re-read when the file changes.
let cache = null;

async function load() {
  const path = sm.path.expand(FILE);
  const st = await sm.fs.stat(path);
  if (!st) throw new Error("no Fork repository list");
  if (cache && cache.mtime === st.modified) return cache;
  const repos = parse(await sm.fs.read(path))
    .filter((r) => typeof r.path === "string" && r.path)
    .map((r) => ({ path: r.path, name: sm.path.basename(r.path), opened: typeof r.opened === "number" ? r.opened : 0 }));
  if (!repos.length) throw new Error("no repositories in Fork's repositories.toml (format changed?)");
  cache = { mtime: st.modified, repos };
  return cache;
}

function repoTile(r) {
  return {
    title: r.name,
    subtitle: tilde(sm.path.dirname(r.path)),
    icon: { symbol: "arrow.triangle.branch", color: "#7FB2FF" },
    data: { open: r.path },
  };
}

// Recently opened first, then the rest by name.
function items(db) {
  const recent = db.repos.filter((r) => r.opened).sort(recentFirst);
  const rest = db.repos.filter((r) => !r.opened).sort(byName);
  return [...recent, ...rest].map(repoTile);
}

function page(all, offset, count) {
  return { items: all.slice(offset, offset + count), hasMore: offset + count < all.length };
}

// Path of Repository → Pull in Fork's menu bar (indices for sm.ax.press).
async function pullPath() {
  const top = await sm.ax.menu(BUNDLE, []);
  const repo = top.find((m) => m.title === "Repository");
  if (!repo) throw new Error("no Repository menu in Fork");
  const pull = (await sm.ax.menu(BUNDLE, [repo.index])).find((m) => m.title.replace(/[.…]+$/, "").trim() === "Pull");
  if (!pull) throw new Error("no Repository → Pull in Fork");
  if (!pull.enabled) throw new Error("open a repository in Fork first");
  return [repo.index, pull.index];
}

plugin({
  description: "Fork: repositories in the app menu, Pull",
  apps: [BUNDLE],

  // The { "app": "Fork" } tile: how many repositories and the latest one.
  async appTile(app) {
    try {
      const db = await load();
      const last = db.repos.filter((r) => r.opened).sort(recentFirst)[0];
      const subtitle = `${db.repos.length} repos` + (last ? ` · ${last.name}` : "");
      return { title: app.name, subtitle, icon: { file: app.path }, refresh: 5000 };
    } catch (e) {
      return { title: app.name, subtitle: String(e.message || e), subtitleColor: "#FF8F80", icon: { file: app.path }, refresh: 30000 };
    }
  },

  async appList(app, offset, count) {
    return page(items(await load()), offset, count);
  },

  actions() {
    return [{ title: "Pull", subtitle: "active repository", icon: { symbol: "arrow.down.circle.fill", color: "#4FD8B8" },
      slot: 4, data: { pull: true } }];
  },

  async activate(d) {
    if (d.pull) {
      if (!sm.ax.running(BUNDLE)) throw new Error("Fork is not running");
      if (!sm.ax.trusted()) {
        sm.ax.requestAccess();
        throw new Error("Pull needs the Accessibility permission");
      }
      await sm.ax.press(BUNDLE, await pullPath());
      return "close";
    }
    // The list keeps repositories whose folder is gone (as Fork does); opening one is an error.
    // The fork CLI itself says nothing in that case.
    if (!(await sm.fs.stat(d.open))) throw new Error(`folder not found: ${tilde(d.open)}`);
    let r;
    try {
      r = await sm.proc.run("fork", ["-C", d.open, "open"], { timeout: 10000 });
    } catch (e) {
      throw new Error("no fork command line tool: install it from Fork settings");
    }
    if (r.code !== 0) throw new Error("fork: " + (r.stderr.trim() || r.stdout.trim() || `code ${r.code}`));
    return "close";
  },
});
