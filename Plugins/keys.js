// "Keys" plugin: send a sequence of key presses to the active app.
//
// In the config:
//   { "keys": ["play"] }
//   { "keys": ["next"] }
//   { "style": { "title": "Area screenshot", "action": { "keys": ["cmd+shift+4"] } } }
//   { "keys": { "keys": ["text:Best regards,", "enter", "text:Alex"] } }
//
// Items: shortcuts ("cmd+shift+4", "ctrl+c", "enter", "f5", "left"), media keys
// ("play", "next", "prev", "volup", "voldown", "mute", "brightness_up", "brightness_down"),
// text ("text:…") and a pause ("delay:200").
// Needs Accessibility permission; macOS asks for it on the first press.
// The menu closes before sending, so the presses go to the app and not to the menu.

const MEDIA_ICONS = { play: "playpause.fill", playpause: "playpause.fill", next: "forward.fill", prev: "backward.fill",
  previous: "backward.fill", volup: "speaker.plus.fill", voldown: "speaker.minus.fill", mute: "speaker.slash.fill",
  brightness_up: "sun.max.fill", brightness_down: "sun.min" };

plugin({
  description: "Keys: shortcuts, media keys (play, next, prev…), typing text",
  params: { anyOf: [{ type: "array", items: { type: "string" }, description: "Key sequence" }, {
    type: "object",
    additionalProperties: false,
    properties: {
      keys: {
        type: "array",
        items: { type: "string" },
        description: "Sequence: \"cmd+c\", \"enter\", \"play\", \"next\", \"text:…\", \"delay:200\"",
      },
      menu: { enum: ["close", "stay"], default: "close",
        description: "stay: the menu stays open (for media keys: press several times)" },
    },
    required: ["keys"],
  }] },

  tile(p) {
    if (Array.isArray(p)) p = { keys: p };
    p = p && typeof p === "object" && !Array.isArray(p) ? p : {};
    const keys = Array.isArray(p.keys) ? p.keys.map(String) : [];
    if (!keys.length) throw new Error("keys: [\"…\"] is required");
    sm.keys.check(keys);
    const first = keys[0].toLowerCase();
    const media = keys.length === 1 && MEDIA_ICONS[first];
    // Media keys don't depend on the active app, so the menu may stay open.
    const stay = p.menu ? p.menu === "stay" : !!media;
    return {
      title: keys.join(" "),
      subtitle: keys.join(" · "),
      icon: { symbol: media || "keyboard", color: "#B8A6F7" },
      data: { keys, stay },
    };
  },

  async activate(d) {
    if (!d.stay) {
      await sm.menu.close();
      await sm.sleep(80); // focus returns to the app
    }
    await sm.keys.send(d.keys);
    return d.stay ? "stay" : "close";
  },
});
