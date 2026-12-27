// "App" plugin: the app menu with "Open" and its actions
// (plugins with apps: [bundle id], the apps config section, menu bar items).
//
//   { "app": "Zed" }        — name, bundle id or path
//
// To launch the app with one press, use { "open": "Zed" }.

plugin({
  description: "App menu: open + actions (projects, menu items…)",
  params: { type: "string", description: "App: name, bundle id or path" },

  tile(name) {
    if (typeof name !== "string" || !name.trim()) throw new Error("app: an app name is required");
    const path = sm.apps.find(name.trim());
    if (!path) throw new Error(`app "${name}" not found`);
    return { title: sm.path.basename(path).replace(/\.app$/, ""), icon: { file: path }, appMenu: path };
  },
});
