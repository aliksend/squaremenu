import Foundation

/// Config JSON Schema: the core (modifier, root, theme, apps, plugins) + `params` of each plugin.
/// Run: `SquareMenu --schema [path]` writes the file (next to the config by default) and exits.
///
/// A plugin describes its cell parameters with the `params` field in plugin({...}):
///   params: { properties: { coin: { type: "string", description: "…" } }, required: ["coin"] }
/// Inside, the whole cell can be referenced: { "$ref": "#/definitions/cell" }.
enum Schema {
    /// Write the schema for the loaded plugins. The file is not touched if unchanged.
    /// Called on every config reload, so the schema always matches the plugins.
    static func write(to url: URL = ConfigLoader.schemaURL) async throws {
        let schema = build(plugins: await PluginHost.shared.schemas())
        let data = try JSONSerialization.data(withJSONObject: schema, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        if (try? Data(contentsOf: url)) == data { return }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    static func run(to path: String?) async {
        let problems = PluginHost.shared.reload()
        for p in problems { FileHandle.standardError.write(Data("warning: \(p)\n".utf8)) }
        let plugins = await PluginHost.shared.schemas()
        let schema = build(plugins: plugins)
        let url = path.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) } ?? ConfigLoader.schemaURL
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: schema, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try data.write(to: url)
            print(url.path)
        } catch {
            FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    /// A cell is `{ "<plugin>": <config> }`: one branch per plugin, the config is described by its `params`.
    static func build(plugins: [String: (description: String?, params: [String: Any]?, settings: [String: Any]?, tile: Bool)]) -> [String: Any] {
        var branches: [[String: Any]] = []
        // Only plugins with tile() can be cells; app plugins are used via { "app": … }.
        for (name, info) in plugins.sorted(by: { $0.key < $1.key }) where info.tile {
            var value: [String: Any] = info.params ?? [:]
            if let d = info.description, value["description"] == nil { value["description"] = d }
            var b: [String: Any] = [
                "type": "object",
                "properties": [name: value],
                "required": [name],
                "additionalProperties": false,
            ]
            if let d = info.description { b["description"] = d }
            branches.append(b)
        }

        let modifier: [String: Any] = ["enum": Array(ConfigLoader.knownModifiers).sorted()]
        let presets = ThemeSpec.presets.keys.sorted()
        var themeProps: [String: Any] = ["preset": ["enum": presets, "description": "Preset theme; custom values go on top of it"]]
        for k in ThemeSpec.colorKeys { themeProps[k] = ["type": "string", "pattern": "^#[0-9A-Fa-f]{6}$"] }
        for k in ThemeSpec.numberKeys { themeProps[k] = ["type": "number", "minimum": 0] }
        themeProps["size"] = ["type": "number", "minimum": 240, "maximum": 1200, "description": "Menu side, pt"]
        themeProps["font"] = ["type": "string", "description": "Font family"]
        themeProps["shadow"] = ["type": "boolean"]
        return [
            "$schema": "http://json-schema.org/draft-07/schema#",
            "title": "SquareMenu config",
            "type": "object",
            "properties": [
                "$schema": ["type": "string"],
                "modifier": [
                    "description": "Modifier of the global hotkeys",
                    "anyOf": [modifier, ["type": "array", "items": modifier]],
                ],
                "theme": [
                    "description": "Appearance: a theme name or an object",
                    "anyOf": [["enum": presets], ["type": "object", "properties": themeProps, "additionalProperties": false]],
                ],
                "badges": [
                    "description": "Dock badges (unread counts) on app tiles; apps.<app>.badges overrides it for one app",
                    "type": "boolean",
                ],
                "plugins": [
                    "description": "Plugin settings: plugin name → its settings",
                    "type": "object",
                    "properties": Dictionary(uniqueKeysWithValues: plugins.compactMap { name, info in
                        info.settings.map { (name, $0 as Any) }
                    }),
                ],
                "apps": [
                    "description": "App settings: name or bundle id → { tiles (9, 4, 6, 1, 2, 3; 7 is \"Open\", 8 is \"Menu\"; 9/6/3 is the list if a plugin gives one), badges }",
                    "type": "object",
                    "additionalProperties": [
                        "type": "object",
                        "properties": [
                            "tiles": ["type": "object", "propertyNames": ["enum": ["9", "4", "6", "1", "2", "3"]],
                                      "additionalProperties": ["$ref": "#/definitions/cell"]],
                            "badges": ["type": "boolean", "description": "Dock badge on this app's tiles (overrides the top-level badges)"],
                        ],
                        "additionalProperties": false,
                    ],
                ],
                "root": [
                    "description": "Root menu cells; key is a numpad key (5 is the center, reserved)",
                    "type": "object",
                    "propertyNames": ["enum": ["1", "2", "3", "4", "6", "7", "8", "9"]],
                    "additionalProperties": ["$ref": "#/definitions/cell"],
                ],
            ],
            "additionalProperties": false,
            "definitions": ["cell": ["anyOf": branches]],
        ]
    }
}
