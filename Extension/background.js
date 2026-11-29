// Relays what the page reports to the Spindle app on this Mac, and hands back any waiting commands.
// Requests are made here, not in the page, so a page's own security rules cannot block them.
const api = typeof browser !== "undefined" ? browser : chrome;
const ENDPOINT = "http://127.0.0.1:38917/report";

api.runtime.onMessage.addListener((msg, sender, sendResponse) => {
  if (!msg || msg.type !== "report" || !sender.tab) return;
  const key = msg.data.b + ":" + sender.tab.id;
  fetch(ENDPOINT, {
    method: "POST",
    headers: { "Content-Type": "application/json", "X-Spindle": "1" },
    body: JSON.stringify(Object.assign({ k: key }, msg.data))
  })
    .then((r) => r.json())
    .then((j) => sendResponse({ ok: true, cmd: j.cmd || [] }))
    .catch(() => sendResponse({ ok: false, cmd: [] }));
  return true; // the answer comes later
});
