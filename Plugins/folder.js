// "Folder" plugin: a custom submenu that can hold any other tiles.
//
//   { "style": { "title": "Utilities", "symbol": "wrench.and.screwdriver", "action": { "folder": {
//       "tiles": { "7": { "open": "Terminal" }, "8": { "fs": "~/Downloads" } },
//       "list": [ { "open": "Safari" } ],        // optional: the right column (9, 6, 3) becomes a list
//   } } } }
//
// Without "list" tiles go on any of the 8 slots; with "list" (even empty) on 7, 8, 4, 1, 2.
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
      tiles: {
        type: "object",
        description: "Tiles by numpad key (with a list: 7, 8, 4, 1, 2)",
        propertyNames: { enum: GRID_SLOTS.map(String) },
        additionalProperties: { $ref: "#/definitions/cell" },
      },
      list: { type: "array", description: "List in the right column (9, 6, 3); then tiles can't go there", items: { $ref: "#/definitions/cell" } },
    },
  },

  tile(f) {
    if (!f || typeof f !== "object") throw new Error("folder: an object { tiles, … } is required");
    for (const key of Object.keys(f)) {
      if (key !== "tiles" && key !== "list") throw new Error(`unknown key "${key}" (allowed: tiles, list)`);
    }
    const hasList = f.list !== undefined;
    const allowed = hasList ? LIST_SLOTS : GRID_SLOTS;
    const tiles = f.tiles || {};
    for (const key of Object.keys(tiles)) {
      if (!allowed.includes(Number(key))) {
        throw new Error(hasList
          ? `with a list tiles go on ${allowed.join(", ")} (9, 6, 3 are the list), not on ${key}`
          : `tiles go on ${allowed.join(", ")}, not on ${key}`);
      }
    }
    return {
      title: "Folder",
      icon: { symbol: "folder.fill", color: "#F6C453" },
      folder: { list: hasList },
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
