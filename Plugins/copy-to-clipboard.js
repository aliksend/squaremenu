// "Copy to clipboard" plugin: copy text.
//
//   { "copy-to-clipboard": "text" }
//   { "style": { "title": "My email", "action": { "copy-to-clipboard": "me@example.com" } } }

plugin({
  description: "Copy text to the clipboard",
  params: { type: "string", description: "What to copy" },

  tile(text) {
    if (typeof text !== "string") throw new Error("copy-to-clipboard: a string is required");
    return { title: "Copy", subtitle: text.length > 40 ? text.slice(0, 39) + "…" : text,
      icon: { symbol: "doc.on.clipboard", color: "#F6C453" }, data: { text } };
  },

  activate(d) {
    sm.clipboard.set(d.text);
    sm.notify("Copied", d.text);
    return "close";
  },
});
