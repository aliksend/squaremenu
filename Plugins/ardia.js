// "Ardia" plugin: extends the Ardia browser app menu with its tabs.
//
//   { "app": "Ardia" }   — the tile shows the tab count; a press opens the app menu, where the
//                          right column has three folders: 9 "Top" (the pinned tiles at the top
//                          of the sidebar), 6 "Pinned" (the pinned list), 3 "Tabs" (regular tabs).
//                          Groups are folders too. A press on a tab switches to it.
// The same menu opens with Num5 when Ardia is in front.
//
// Data comes from Ardia's control socket via its CLI (`ardia call workspace --json`, Ardia must be
// running); the tabs are those of the focused Ardia window.

const BUNDLE = "com.ardia.browser";
const CACHE_MS = 2000;

async function ardia(args) {
  const r = await sm.proc.run("ardia", ["call", ...args, "--json"], { timeout: 5000 });
  if (r.code !== 0) {
    const msg = (r.stderr.trim().split("\n").pop() || `code ${r.code}`);
    throw new Error(r.code === 2 ? `Ardia is not reachable (${msg})` : msg);
  }
  return r.stdout.trim() ? JSON.parse(r.stdout) : null;
}

// The shown space of the focused window: { topApps, pinned, tabs }.
let cache = null; // { time, promise }
function space() {
  if (cache && Date.now() - cache.time < CACHE_MS) return cache.promise;
  const promise = ardia(["workspace"]).then((w) => {
    const windows = (w && w.windows) || [];
    const win = windows.find((x) => x.focused) || windows[0];
    if (!win) throw new Error("no Ardia window");
    return (win.spaces || []).find((s) => s.shown) || win.spaces[0];
  });
  cache = { time: Date.now(), promise };
  promise.catch(() => { cache = null; });
  return promise;
}

// Items of a folder: a section, or a group inside it (found by id).
function findGroup(items, id) {
  for (const it of items || []) {
    if (!Array.isArray(it.items)) continue;
    if (it.id === id) return it;
    const g = findGroup(it.items, id);
    if (g) return g;
  }
  return null;
}

// Every tab of a section, groups included (for counts).
function countTabs(items) {
  return (items || []).reduce((n, it) => n + (Array.isArray(it.items) ? countTabs(it.items) : 1), 0);
}

function host(url) {
  const m = String(url || "").match(/^[a-z]+:\/\/([^/?#]+)/i);
  return m ? m[1].replace(/^www\./, "") : String(url || "");
}

function tabTile(t) {
  return {
    title: t.customTitle || t.title || host(t.url) || "Untitled",
    subtitle: host(t.url),
    icon: t.active ? { symbol: "checkmark.circle.fill", color: "#4FD8B8" }
        : { symbol: "globe", color: "#7FB2FF" },
    data: { tab: t.id },
  };
}

function itemTile(it, section) {
  if (!Array.isArray(it.items)) return tabTile(it);
  return { title: it.name || it.label || "Group", subtitle: `${countTabs(it.items)} tabs`,
    icon: { symbol: "folder.fill", color: "#B8A6F7" }, folder: { layout: "list" }, data: { section, group: it.id } };
}

const SECTIONS = [
  { key: "topApps", title: "Top", subtitle: "pinned tiles", icon: { symbol: "square.grid.2x2.fill", color: "#B8A6F7" } },
  { key: "pinned", title: "Pinned", subtitle: "pinned tabs", icon: { symbol: "pin.fill", color: "#F6C453" } },
  { key: "tabs", title: "Tabs", subtitle: "regular tabs", icon: { symbol: "square.on.square", color: "#7FB2FF" } },
];

plugin({
  description: "Ardia: tabs in the app menu (top pinned, pinned, regular)",
  apps: [BUNDLE],

  // The { "app": "Ardia" } tile: the tab count of the focused window.
  async appTile(app) {
    try {
      const s = await space();
      const n = countTabs(s.tabs);
      const p = countTabs(s.topApps) + countTabs(s.pinned);
      return { title: app.name, subtitle: `${n} tabs · ${p} pinned`, icon: { file: app.path }, refresh: 5000 };
    } catch (e) {
      return { title: app.name, subtitle: String(e.message || e), subtitleColor: "#FF8F80", icon: { file: app.path }, refresh: 30000 };
    }
  },

  // The right column of the app menu: 9 Top, 6 Pinned, 3 Tabs (folders).
  async appList(app, offset, count) {
    if (!app.running) return { items: [], hasMore: false };
    const s = await space();
    const items = SECTIONS.map((x) => ({ title: x.title, subtitle: `${countTabs(s[x.key])} · ${x.subtitle}`,
      icon: x.icon, folder: { layout: "list" }, data: { section: x.key } }));
    return { items: items.slice(offset, offset + count), hasMore: offset + count < items.length };
  },

  children() {
    return [];
  },

  // Contents of a folder: tabs as items, groups as folders.
  async list(d, offset, count) {
    const s = await space();
    const items = d.group ? (findGroup(s[d.section], d.group) || { items: [] }).items : s[d.section];
    const all = items || [];
    return { items: all.slice(offset, offset + count).map((it) => itemTile(it, d.section)), hasMore: offset + count < all.length };
  },

  async activate(d) {
    await ardia(["activate_tab", "-p", `tab=${d.tab}`]);
    cache = null;
    return "close";
  },
});
