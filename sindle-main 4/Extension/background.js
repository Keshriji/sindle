// Relays what the page reports to the Spindle app on this Mac, and hands back commands (play, pause, next, previous).
// Requests are made here, not in the page, so a page's own security rules cannot block them.
const api = typeof browser !== "undefined" ? browser : chrome;
const BASE = "http://127.0.0.1:38917";
const HEADERS = { "Content-Type": "application/json", "X-Spindle": "1" };

api.runtime.onMessage.addListener((msg, sender, sendResponse) => {
  if (!msg || msg.type !== "report" || !sender.tab) return;
  waitForCommands();                              // starts once; does nothing if already running
  const key = msg.data.b + ":" + sender.tab.id;
  fetch(BASE + "/report", { method: "POST", headers: HEADERS, body: JSON.stringify(Object.assign({}, msg.data, { k: key })) })
    .then((r) => r.json())
    .then((j) => sendResponse({ ok: true, cmd: j.cmd || [] }))
    .catch(() => sendResponse({ ok: false, cmd: [] }));
  return true; // the answer comes later
});

// One request is always held open on Spindle. When a button is pressed in the island, Spindle answers it at once,
// so the command reaches the tab in a few milliseconds instead of waiting for the next report.
let waiting = false;
async function waitForCommands() {
  if (waiting) return;
  waiting = true;
  for (;;) {
    try {
      const r = await fetch(BASE + "/wait", { headers: HEADERS });
      const j = await r.json();
      if (j.k && j.cmd && j.cmd.length) {
        const tabId = parseInt(j.k.split(":").pop(), 10);
        for (const cmd of j.cmd) {
          try { Promise.resolve(api.tabs.sendMessage(tabId, { type: "cmd", cmd: cmd })).catch(() => {}); } catch (e) {}
        }
      }
    } catch (e) {
      await new Promise((res) => setTimeout(res, 2000));   // Spindle is not running; try again shortly
    }
  }
}
waitForCommands();
