// "Folder" plugin: a custom submenu that can hold any other tiles.
//
//   { "style": { "title": "Utilities", "symbol": "wrench.and.screwdriver", "action": { "folder": {
//       "layout": "grid",                        // "grid": 8 tiles; "list": 5 tiles + a list on the right
//       "tiles": { "7": { "open": "Terminal" }, "8": { "fs": "~/Downloads" } },
//       "list": [ { "open": "Safari" } ],        // only for layout: "list"
//   } } } }
//
// The folder title and icon are set via the style plugin (default "Folder").
//
// Tiles inside are regular config cells: the host builds them (through any plugins,
// including nested folders). For that the plugin returns { cell, slot }.

const GRID_SLOTS = [7, 8, 9, 4, 6, 1, 2, 3];
const LIST_SLOTS = [7, 8, 4, 1, 2];

plugin({
  description: "Folder with any tiles",
  params: {
    type: "object",
    additionalProperties: false,
    properties: {
      layout: { enum: ["grid", "list"], default: "grid", description: "grid: 8 tiles, list: 5 tiles + a list on the right" },
      tiles: {
        type: "object",
        description: "Tiles by numpad key (grid: 7,8,9,4,6,1,2,3; list: 7,8,4,1,2)",
        propertyNames: { enum: GRID_SLOTS.map(String) },
        additionalProperties: { $ref: "#/definitions/cell" },
      },
      list: { type: "array", description: "List on the right (layout: list only)", items: { $ref: "#/definitions/cell" } },
    },
  },

  tile(f) {
    if (!f || typeof f !== "object") throw new Error("folder: an object { tiles, … } is required");
    const layout = f.layout || "grid";
    if (layout !== "grid" && layout !== "list") throw new Error(`unknown layout "${layout}" (allowed: grid, list)`);
    const allowed = layout === "grid" ? GRID_SLOTS : LIST_SLOTS;
    const tiles = f.tiles || {};
    for (const key of Object.keys(tiles)) {
      if (!allowed.includes(Number(key))) {
        throw new Error(`in layout ${layout} tiles go on ${allowed.join(", ")}, not on ${key}`);
      }
    }
    if (layout === "grid" && f.list && f.list.length) throw new Error('only the "list" layout has a list');
    return {
      title: "Folder",
      icon: { symbol: "folder.fill", color: "#F6C453" },
      folder: { layout },
      data: { tiles, list: f.list || [] },
    };
  },

  children(data) {
    return {
      tiles: Object.entries(data.tiles).map(([slot, cell]) => ({ cell, slot: Number(slot) })),
      list: data.list.map((cell) => ({ cell })),
    };
  },
});
