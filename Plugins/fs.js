// File system plugin: a folder shows its contents as a list on the right, the left tiles are
// actions on the folder; a file opens.
//
//   { "fs": "~/Downloads" }
//   { "fs": { "path": "~/Downloads", "sort": "added", "order": "desc" } }   — newest first
//   { "fs": { "path": "~/Projects", "depth": 1 } }   — folders in the list open in Finder, not as submenus
//
// sort: name (default), modified, created, added (date added), size.
// order: asc / desc (default: asc for name, desc for the rest).
// depth: how many folder levels can be browsed in the menu (1 = only this folder). No depth = unlimited.
// dirsFirst: folders first in the list (default: only when sorting by name).
//
// Actions are regular config cells with substitutions {path} (full path) and {name} (folder name).
// There are no actions by default. For all folders, set them in the plugin settings as an object
// "slot (7, 8, 4, 1, 2) → cell":
//   "plugins": { "fs": { "actions": {
//     "7": { "style": { "title": "Open in Zed", "symbol": "chevron.left.forwardslash.chevron.right",
//                       "action": { "command": { "run": ["/Applications/Zed.app/Contents/MacOS/cli", "{path}"] } } } }
//   } } }
// or for one folder, the same in its cell: { "fs": { "path": …, "actions": { "7": … } } }.
//
// The disk is read asynchronously, the list is paged.

const CACHE_MS = 5000;
const ACTION_SLOTS = ["7", "8", "4", "1", "2"];

// {path} / {name} in every string of a cell.
function substitute(v, vars) {
  if (typeof v === "string") return v.replace(/\{(path|name)\}/g, (_, k) => vars[k]);
  if (Array.isArray(v)) return v.map((x) => substitute(x, vars));
  if (v && typeof v === "object") return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, substitute(x, vars)]));
  return v;
}

function actionsOrNull(a) {
  return a && typeof a === "object" && !Array.isArray(a) ? a : null;
}

const SORTS = ["name", "modified", "created", "added", "size"];

function opts(p, path) {
  const sort = SORTS.includes(p.sort) ? p.sort : "name";
  return {
    path,
    sort,
    order: p.order === "asc" || p.order === "desc" ? p.order : sort === "name" ? "asc" : "desc",
    dirsFirst: p.dirsFirst != null ? !!p.dirsFirst : sort === "name",
    depth: p.depth > 0 ? Math.floor(p.depth) : null,
    hidden: !!p.hidden,
    // Actions of this cell; otherwise the plugin settings are used.
    actions: actionsOrNull(p.actions),
  };
}

const isDir = (e) => e.isDir && !e.isPackage;

function entryNode(e, o) {
  if (isDir(e)) {
    // Depth is exhausted: the folder opens in Finder.
    if (o.depth != null && o.depth <= 1) return { title: e.displayName, icon: { file: e.path }, open: e.path };
    return {
      title: e.displayName,
      icon: { file: e.path },
      folder: { layout: "list" },
      data: { ...o, path: e.path, depth: o.depth == null ? null : o.depth - 1 },
    };
  }
  return { title: e.displayName.replace(/\.app$/, ""), icon: { file: e.path }, open: e.path };
}

function compare(o) {
  const dir = o.order === "asc" ? 1 : -1;
  const byName = (a, b) => a.displayName.localeCompare(b.displayName, undefined, { numeric: true, sensitivity: "base" });
  return (a, b) => {
    if (o.dirsFirst && isDir(a) !== isDir(b)) return isDir(a) ? -1 : 1;
    const c = o.sort === "name" ? byName(a, b) : (a[o.sort] || 0) - (b[o.sort] || 0);
    return c !== 0 ? c * dir : byName(a, b);
  };
}

// Sorted folder contents; a shared Promise in the cache, so pages read the disk once.
const cache = {};
function entries(o) {
  const key = [o.path, o.hidden, o.sort, o.order, o.dirsFirst].join("|");
  const c = cache[key];
  if (c && Date.now() - c.time < CACHE_MS) return c.promise;
  const promise = sm.fs.list(o.path).then((all) => (o.hidden ? all : all.filter((e) => !e.isHidden)).sort(compare(o)));
  cache[key] = { time: Date.now(), promise };
  promise.catch(() => delete cache[key]);
  return promise;
}

const actionsSchema = (description) => ({
  type: "object",
  propertyNames: { enum: ACTION_SLOTS },
  additionalProperties: { $ref: "#/definitions/cell" },
  description,
});

plugin({
  description: "Folder: contents as a list on the right + actions; file: open",
  // Settings live in the "plugins": { "fs": { … } } config section.
  settings: {
    type: "object",
    additionalProperties: false,
    properties: {
      actions: actionsSchema("Actions for all folders (slots 7, 8, 4, 1, 2); {path} and {name} are substituted"),
    },
  },
  params: {
    anyOf: [
      { type: "string", description: "Path to a file or folder (~ allowed)" },
      {
        type: "object",
        additionalProperties: false,
        properties: {
          path: { type: "string", description: "Path to a file or folder (~ allowed)" },
          sort: { enum: SORTS, default: "name", description: "Sort: name, modified, created, added (date added), size" },
          order: { enum: ["asc", "desc"], description: "Order (default: asc for name, desc for the rest)" },
          depth: { type: "number", minimum: 1, description: "How many folder levels to browse in the menu (1 = nested folders open in Finder)" },
          dirsFirst: { type: "boolean", description: "Folders first (default: when sorting by name)" },
          hidden: { type: "boolean", default: false, description: "Show hidden files" },
          actions: actionsSchema("Actions of this folder (instead of the plugin settings); {path} and {name} are substituted"),
        },
        required: ["path"],
      },
    ],
  },

  async tile(params) {
    if (typeof params === "string") params = { path: params };
    if (!params || !params.path) throw new Error("fs: path is required");
    const st = await sm.fs.stat(params.path);
    if (!st) throw new Error("no such path: " + sm.path.expand(params.path));
    const o = opts(params, st.path);
    // The configured folder itself always opens in the menu; depth limits nested ones.
    if (isDir(st)) return { title: st.displayName, icon: { file: st.path }, folder: { layout: "list" }, data: o };
    return entryNode(st, o);
  },

  // Tiles are actions on the folder itself (cells with {path}/{name}; the host builds them).
  children(o) {
    const actions = o.actions || actionsOrNull(sm.config.actions) || {};
    const vars = { path: o.path, name: sm.path.basename(o.path) };
    return Object.entries(actions).map(([slot, cell]) => ({ cell: substitute(cell, vars), slot: Number(slot) }));
  },

  // Contents, paged, in the right column.
  async list(o, offset, count) {
    const all = await entries(o);
    return { items: all.slice(offset, offset + count).map((e) => entryNode(e, o)), hasMore: offset + count < all.length };
  },
});
