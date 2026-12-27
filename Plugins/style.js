// "Style" plugin: custom title, icon and color for any tile.
//
//   { "style": { "title": "Mail", "symbol": "envelope.fill", "color": "#7FB2FF",
//                "action": { "open": "Mail" } } }
//
// action is any cell (with any plugin); title, subtitle, symbol (SF Symbol), color
// (symbol color), tint (tile color) replace what its plugin returned, also after refreshes.

plugin({
  description: "Custom title / icon / color for any tile (action is the cell itself)",
  params: {
    type: "object",
    properties: {
      action: { $ref: "#/definitions/cell", description: "The cell being styled" },
      title: { type: "string" },
      subtitle: { type: "string" },
      symbol: { type: "string", description: "SF Symbol, e.g. \"globe\"" },
      color: { type: "string", pattern: "^#[0-9A-Fa-f]{6}$", description: "Symbol color" },
      tint: { type: "string", pattern: "^#[0-9A-Fa-f]{6}$", description: "Tile color" },
    },
    required: ["action"],
    additionalProperties: false,
  },

  tile(p) {
    if (!p || typeof p !== "object" || !p.action) throw new Error("style: action is required (the cell being styled)");
    return { cell: p.action, title: p.title, subtitle: p.subtitle, symbol: p.symbol, color: p.color, tint: p.tint };
  },
});
