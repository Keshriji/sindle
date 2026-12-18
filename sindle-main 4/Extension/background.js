// Relays what the page reports to the Spindle app on this Mac, and hands back commands (play, pause, next, previous).
// Requests are made here, not in the page, so a page's own security rules cannot block them.
const api = typeof browser !== "undefined" ? browser : chrome;
const BASE = "http://127.0.0.1:38917";

// The pairing code the user copied from Spindle Settings. Kept in the extension's own storage.
async function getToken() {
  try {
    const r = await api.storage.local.get("pairToken");
    return typeof r.pairToken === "string" ? r.pairToken : "";
  } catch (e) {
    return "";
  }
}

function headers(token) {
  return { "Content-Type": "application/json", "X-Spindle": "1", "X-Spindle-Token": token };
}

api.runtime.onMessage.addListener((msg, sender, sendResponse) => {
  if (!msg || msg.type !== "report" || !sender.tab) return;
  waitForCommands();                              // starts once; does nothing if already running
  const key = msg.data.b + ":" + sender.tab.id;
  getToken().then((token) => {
    if (!token) { sendResponse({ ok: false, paired: false, cmd: [] }); return; }
    return fetch(BASE + "/report", { method: "POST", headers: headers(token), body: JSON.stringify(Object.assign({}, msg.data, { k: key })) })
      .then((r) => {
        if (r.status === 401) { sendResponse({ ok: false, paired: false, cmd: [] }); throw new Error("unpaired"); }
        return r.json().then((j) => sendResponse({ ok: r.ok, cmd: j.cmd || [] }));
      })
      .catch(() => {});
  }).catch(() => sendResponse({ ok: false, cmd: [] }));
  return true; // the answer comes later
});

// One request is always held open on Spindle. When a button is pressed in the island, Spindle answers it at once,
// so the command reaches the tab in a few milliseconds instead of waiting for the next report.
let waiting = false;
async function waitForCommands() {
  if (waiting) return;
  waiting = true;
  for (;;) {
    const token = await getToken();
    if (!token) {
      await new Promise((res) => setTimeout(res, 5000));   // not paired yet
      continue;
    }
    const started = Date.now();
    try {
      const r = await fetch(BASE + "/wait", { headers: headers(token) });
      const j = await r.json().catch(() => ({}));
      if (r.status === 401) {
        await new Promise((res) => setTimeout(res, 5000));
        continue;
      }
      if (j.k && j.cmd && j.cmd.length) {
        const tabId = parseInt(j.k.split(":").pop(), 10);
        for (const cmd of j.cmd) {
          try { Promise.resolve(api.tabs.sendMessage(tabId, { type: "cmd", cmd: cmd })).catch(() => {}); } catch (e) {}
        }
      }
      if (Date.now() - started < 1000) {
        // The bridge normally holds /wait for 20 s. An instant reply (for example, all waiter
        // slots in use) must not make this loop hammer the app.
        await new Promise((res) => setTimeout(res, 1000));
      }
    } catch (e) {
      await new Promise((res) => setTimeout(res, 2000));   // Spindle is not running; try again shortly
    }
  }
}

api.storage.onChanged.addListener((changes) => {
  if (changes.pairToken) waitForCommands();
});
waitForCommands();
