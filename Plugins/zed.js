// "Zed" plugin: extends the Zed app menu with recent projects.
//
//   { "app": "Zed" }   — the tile says "recent projects"; a press opens the app menu:
//                        recent projects on the right (a press opens the project),
//                        actions from the apps config section.
// The same menu opens with Num5 when Zed is in front. Zed Preview and Nightly work too:
// the channel comes from the app's bundle id.
//
// Reads the workspace history from the Zed database
// (~/Library/Application Support/Zed/db/0-<channel>/db.sqlite) via the system sqlite3
// in read-only mode. A project opens via the Zed CLI; SSH projects via ssh://.

const LIMIT = 50;

const home = sm.home;
const tilde = (p) => (p.startsWith(home) ? "~" + p.slice(home.length) : p);

function channel(bundleId) {
  return bundleId.endsWith("Preview") ? "preview" : bundleId.endsWith("Nightly") ? "nightly" : "stable";
}

async function recent(app) {
  const db = sm.path.expand(`~/Library/Application Support/Zed/db/0-${channel(app.bundleId)}/db.sqlite`);
  if (!(await sm.fs.stat(db))) throw new Error(`no Zed database: ${tilde(db)}`);
  const sql = `
    select w.paths, w.timestamp, r.kind, r.host, r.user, r.port
    from workspaces w left join remote_connections r on r.id = w.remote_connection_id
    where w.paths is not null and w.paths != ''
    order by w.timestamp desc limit ${LIMIT}`;
  const r = await sm.proc.run("/usr/bin/sqlite3", ["-readonly", "-json", `file:${db}?mode=ro`, sql], { timeout: 5000 });
  if (r.code !== 0) throw new Error("sqlite3: " + (r.stderr.trim() || `code ${r.code}`));
  return r.stdout.trim() ? JSON.parse(r.stdout) : [];
}

function projectTile(row, cli) {
  const paths = row.paths.split("\n").filter(Boolean);
  const names = paths.map((p) => sm.path.basename(p));
  const title = names.length > 1 ? `${names[0]} +${names.length - 1}` : names[0];
  if (row.kind) {
    const host = `${row.user ? row.user + "@" : ""}${row.host}${row.port ? ":" + row.port : ""}`;
    return {
      title,
      subtitle: `ssh · ${row.host}`,
      icon: { symbol: "server.rack", color: "#7FB2FF" },
      data: { cli, args: paths.map((p) => `ssh://${host}${p.startsWith("/") ? "" : "/"}${p}`) },
    };
  }
  return {
    title,
    subtitle: tilde(sm.path.dirname(paths[0])),
    icon: { file: paths[0] },
    data: { cli, args: paths },
  };
}

plugin({
  description: "Zed: recent projects in the app menu",
  apps: ["dev.zed.Zed", "dev.zed.Zed-Preview", "dev.zed.Zed-Nightly"],

  // The { "app": "Zed" } tile.
  appTile(app) {
    return { title: app.name, subtitle: "recent projects", icon: { file: app.path } };
  },

  // Recent projects on the right of the app menu; actions live in the apps config section.
  async appList(app, offset, count) {
    const cli = app.path + "/Contents/MacOS/cli";
    const all = await recent(app);
    return { items: all.slice(offset, offset + count).map((row) => projectTile(row, cli)), hasMore: offset + count < all.length };
  },

  async activate(d) {
    const r = await sm.proc.run(d.cli, d.args, { timeout: 10000 });
    if (r.code !== 0) throw new Error("zed: " + (r.stderr.trim() || `code ${r.code}`));
    return "close";
  },
});
