// Runs in every page. Looks for a media element that is really playing sound and reports it to Spindle.
(function () {
  if (window.top !== window) return;
  const api = typeof browser !== "undefined" ? browser : chrome;
  const ua = navigator.userAgent;
  const BROWSER = /Edg\//.test(ua) ? "Microsoft Edge" : /Chrome\//.test(ua) ? "Google Chrome" : /Firefox\//.test(ua) ? "Firefox" : "Safari";

  let reporting = false;   // true after a report, so one "gone" message can be sent when the media stops
  let busy = false;

  function candidates() { return Array.from(document.querySelectorAll("video,audio")); }

  // The element that is making sound now; otherwise one that was played and is paused part-way through.
  function pick() {
    const all = candidates();
    const real = (v) => !(v.duration > 0 && v.duration < 15) && isFinite(v.currentTime);   // skips short banner loops
    const playing = all.find((v) => !v.paused && !v.ended && !v.muted && v.volume > 0 && v.readyState > 2 && real(v));
    if (playing) return playing;
    return all.find((v) => v.paused && v.currentTime > 1 && v.duration > 15 && !v.ended) || null;
  }

  function youTubeId() {
    try {
      const u = new URL(location.href);
      if (/(^|\.)youtube\.com$/.test(u.hostname) && u.searchParams.get("v")) return u.searchParams.get("v");
    } catch (e) {}
    return "";
  }

  function snapshot(v) {
    const ms = navigator.mediaSession && navigator.mediaSession.metadata;
    let art = "";
    if (ms && ms.artwork && ms.artwork.length) art = ms.artwork[ms.artwork.length - 1].src || "";
    const yt = youTubeId();
    if (!art && yt) art = "https://i.ytimg.com/vi/" + yt + "/hqdefault.jpg";
    let title = (ms && ms.title) || document.title.replace(/^\(\d+\)\s*/, "").replace(/\s*[-–|]\s*YouTube$/, "");
    let artist = (ms && ms.artist) || "";
    if (!artist && yt) {
      const ch = document.querySelector("ytd-channel-name a, #owner #channel-name a");
      artist = ch ? ch.textContent.trim() : "";
    }
    return {
      b: BROWSER, title: title, artist: artist, art: art, host: location.hostname.replace(/^www\./, ""),
      pos: v.currentTime || 0, dur: isFinite(v.duration) ? v.duration : 0, playing: !v.paused && !v.ended
    };
  }

  function click(selectors) {
    for (const s of selectors) {
      const b = document.querySelector(s);
      if (b) { b.click(); return true; }
    }
    return false;
  }

  function run(cmd) {
    const v = pick() || candidates()[0];
    if (cmd.indexOf("seek:") === 0) {
      const to = parseFloat(cmd.slice(5));
      if (v && isFinite(to)) v.currentTime = to;
    } else if (cmd === "next track") {
      click([".ytp-next-button", "[data-testid=control-button-skip-forward]", "[aria-label=Next]", "[aria-label='Next track']",
             ".skipControl__next", ".next-button", "button[title='Next']"]);
    } else if (cmd === "previous track") {
      if (!click([".ytp-prev-button", "[data-testid=control-button-skip-back]", "[aria-label=Previous]", "[aria-label='Previous track']",
                  ".skipControl__previous", ".previous-button", "button[title='Previous']"]) && v) v.currentTime = 0;
    } else if (v) {
      if (v.paused) { try { v.play().catch(() => {}); } catch (e) {} } else v.pause();
    }
  }

  function tick() {
    if (busy) return;
    const v = pick();
    if (!v) {
      if (reporting) {
        reporting = false;
        try { api.runtime.sendMessage({ type: "report", data: { b: BROWSER, gone: true } }); } catch (e) {}
      }
      return;
    }
    busy = true;
    reporting = true;
    let p;
    try { p = api.runtime.sendMessage({ type: "report", data: snapshot(v) }); } catch (e) { busy = false; return; }
    Promise.resolve(p).then((r) => { if (r && r.cmd) r.cmd.forEach(run); }).catch(() => {}).then(() => { busy = false; });
  }

  // Commands pushed from Spindle through the background script; report the new state straight afterwards.
  api.runtime.onMessage.addListener((m) => {
    if (m && m.type === "cmd") { run(m.cmd); setTimeout(tick, 120); setTimeout(tick, 600); }
  });

  setInterval(tick, 1000);
  for (const ev of ["play", "pause", "ended", "loadedmetadata", "seeked"]) document.addEventListener(ev, tick, true);
})();
