// "Open" plugin: an app, a file/folder or a link, with one press.
//
//   { "open": "Safari" }                 — an app (name or bundle id)
//   { "open": "~/Documents/plan.pdf" }   — a file or folder (path with / or ~)
//   { "open": "https://github.com" }     — a link (has a scheme: https:, mailto:, …)

const SCHEME = /^[a-z][a-z0-9+.-]*:/i;

plugin({
  description: "Open an app, a file/folder or a link",
  params: { type: "string", description: "App (name / bundle id), path (/ or ~) or link (with a scheme)" },

  async tile(target) {
    if (typeof target !== "string" || !target.trim()) throw new Error("open: a string is required");
    const t = target.trim();
    if (t.startsWith("/") || t.startsWith("~")) {
      const st = await sm.fs.stat(t);
      if (!st) throw new Error("no such path: " + sm.path.expand(t));
      return { title: st.displayName.replace(/\.app$/, ""), icon: { file: st.path }, open: st.path };
    }
    if (SCHEME.test(t)) {
      const host = t.match(/^[a-z][a-z0-9+.-]*:\/\/([^/?#]+)/i);
      return { title: host ? host[1] : t, icon: { symbol: "link" }, open: t };
    }
    const app = sm.apps.find(t);
    if (!app) throw new Error(`app "${t}" not found (for a file use a path with / or ~, for a link use a scheme like https://)`);
    return { title: sm.path.basename(app).replace(/\.app$/, ""), icon: { file: app }, open: app };
  },
});
