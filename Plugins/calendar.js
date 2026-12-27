// "Calendar" plugin: the next meeting; a press joins the call.
//
// In the config:
//   { "calendar": {} }                                         — the next meeting
//   { "calendar": { "view": "today" } }                        — folder: today's meetings
//   { "calendar": { "calendars": ["Work"], "hours": 12 } }
//
// Data comes from the system calendar (EventKit: iCloud, Google, Exchange, whatever is
// connected in Calendar). macOS asks for permission on the first press.
// The call link is searched in the event url, location and notes (Zoom, Meet, Teams etc.).

const SOON_MS = 5 * 60 * 1000;
const LINK = /https?:\/\/[^\s<>"']*(zoom\.us\/(j|my|w)\/|meet\.google\.com\/|teams\.microsoft\.com\/l\/meetup-join|teams\.live\.com\/meet|whereby\.com\/|meet\.jit\.si\/|webex\.com\/|telemost\.yandex\.ru\/|facetime\.apple\.com\/)[^\s<>"']*/i;

function meetingLink(e) {
  for (const s of [e.url, e.location, e.notes]) {
    const m = s && String(s).match(LINK);
    if (m) return m[0].replace(/[).,]+$/, "");
  }
  return null;
}

const pad = (n) => String(n).padStart(2, "0");
const hm = (ms) => { const d = new Date(ms); return `${pad(d.getHours())}:${pad(d.getMinutes())}`; };

function until(ms) {
  const m = Math.round((ms - Date.now()) / 60000);
  if (m <= 0) return "now";
  if (m < 60) return `in ${m} min`;
  const h = Math.floor(m / 60);
  return `in ${h} h${m % 60 ? " " + (m % 60) + " m" : ""}`;
}

function opts(p) {
  return { view: p.view || "next", calendars: p.calendars, hours: p.hours || 24,
    allDay: !!p.allDay };
}

async function upcoming(o, from, to) {
  const list = await sm.calendar.events({ from, to, calendars: o.calendars });
  return list.filter((e) => (o.allDay || !e.allDay) && e.end > Date.now());
}

function noAccess(o, status) {
  return {
    title: "Calendar",
    subtitle: status === "notDetermined" ? "access needed" : "access denied",
    subtitleColor: "#FF8F80",
    icon: { symbol: "calendar.badge.exclamationmark", color: "#FF8F80" },
    data: { ...o, needAccess: true },
  };
}

function eventTile(e, extra) {
  const link = meetingLink(e);
  const now = Date.now();
  const ongoing = e.start <= now;
  const soon = !ongoing && e.start - now <= SOON_MS;
  return {
    title: e.title || "(untitled)",
    subtitle: e.allDay ? "all day" : ongoing ? `now · until ${hm(e.end)}` : `${hm(e.start)} · ${until(e.start)}`,
    icon: link ? { symbol: "video.fill", color: e.color || "#7FB2FF" } : { symbol: "calendar", color: e.color || "#7FB2FF" },
    tint: ongoing || soon ? "#2E6B8F" : undefined,
    data: { link },
    ...extra,
  };
}

async function nextView(o) {
  const status = sm.calendar.status();
  if (status !== "authorized") return { ...noAccess(o, status), refresh: 30000 };
  const now = Date.now();
  const events = await upcoming(o, now - 12 * 3600 * 1000, now + o.hours * 3600 * 1000);
  const e = events[0];
  if (!e) {
    return { title: "Calendar", subtitle: `nothing in ${o.hours} h`, icon: { symbol: "calendar", color: "#A9A3D6" },
      data: o, refresh: 60000 };
  }
  return eventTile(e, { data: { ...o, link: meetingLink(e) }, refresh: 30000 });
}

function todayView(o) {
  const status = sm.calendar.status();
  if (status !== "authorized") return noAccess(o, status);
  return { title: "Today", subtitle: "today's meetings", icon: { symbol: "calendar", color: "#7FB2FF" },
    folder: { layout: "list" }, data: o };
}

plugin({
  description: "Calendar: the next meeting (a press joins it) or a folder of today's meetings",
  params: {
    type: "object",
    additionalProperties: false,
    properties: {
      view: { enum: ["next", "today"], default: "next", description: "next: the next meeting, today: a folder for today" },
      calendars: { type: "array", items: { type: "string" }, description: "Only these calendars (by name)" },
      hours: { type: "number", default: 24, description: "How far ahead to look for the next meeting, h" },
      allDay: { type: "boolean", default: false, description: "Include all-day events" },
    },
  },

  tile(p) {
    p = p && typeof p === "object" && !Array.isArray(p) ? p : {};
    const o = opts(p);
    return o.view === "today" ? todayView(o) : nextView(o);
  },

  update(o) {
    return o.view === "today" ? todayView(o) : nextView(o);
  },

  async children(o) {
    const start = new Date();
    start.setHours(0, 0, 0, 0);
    const events = await sm.calendar.events({ from: start.getTime(), to: start.getTime() + 24 * 3600 * 1000, calendars: o.calendars });
    return {
      tiles: [{ title: "Calendar", icon: { symbol: "calendar", color: "#7FB2FF" }, open: "Calendar", slot: 7 }],
      list: events.filter((e) => o.allDay || !e.allDay).map((e) => eventTile(e)),
    };
  },

  async activate(d) {
    if (d.needAccess) {
      const ok = await sm.calendar.requestAccess();
      if (!ok) sm.open("x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars");
      return { after: "stay", tile: d.view === "today" ? todayView(d) : await nextView(d) };
    }
    sm.open(d.link || "Calendar");
    return "close";
  },
});
