const api = typeof browser !== "undefined" ? browser : chrome;
const code = document.getElementById("code");
const status = document.getElementById("status");

function clean(raw) {
  const hex = (raw || "").toUpperCase().replace(/[^0-9A-F]/g, "");
  return hex.length === 32 ? hex.toLowerCase() : "";
}

function show(text, ok) {
  status.textContent = text;
  status.className = ok === true ? "ok" : ok === false ? "bad" : "";
}

async function check(token) {
  if (!token) { show("Not paired.", false); return; }
  try {
    const r = await fetch("http://127.0.0.1:38917/ping", {
      headers: { "Content-Type": "application/json", "X-Spindle": "1", "X-Spindle-Token": token }
    });
    if (r.ok) show("Paired and connected to Spindle.", true);
    else show("Code is wrong, or Spindle has a new code.", false);
  } catch (e) {
    show("Paired, but Spindle is not running.", null);
  }
}

api.storage.local.get("pairToken").then((r) => {
  const token = r && r.pairToken ? r.pairToken : "";
  if (token) code.value = token;
  check(token);
}).catch(() => show("Could not read the saved code.", false));

document.getElementById("save").addEventListener("click", async () => {
  const token = clean(code.value);
  if (!token) { show("The code must have 32 letters and numbers.", false); return; }
  code.value = token;
  await api.storage.local.set({ pairToken: token });
  await check(token);
});

document.getElementById("clear").addEventListener("click", async () => {
  code.value = "";
  await api.storage.local.remove("pairToken");
  show("Forgotten.", null);
});
