// Interactive preview of the QuotaSwap menu. Mirrors the app's layout and
// pace rule: red when usage leads elapsed time by more than 5 points,
// green when it trails by more than 5, yellow in between. The menu bar label
// mirrors MenuBarGauge.swift.

const VERSION = "0.4.3";

const HOUR = 3600;
const WINDOWS = { five: 5 * HOUR, week: 7 * 24 * HOUR };

const accounts = [
  { id: "a", email: "alex@acme.dev",
    five: { used: 42, elapsed: 0.13 }, week: { used: 26, elapsed: 0.62 } },
  { id: "b", email: "alex@sidequest.dev",
    five: { used: 0, elapsed: null }, week: { used: 88, elapsed: 0.79 } },
];

const state = { current: "a", pending: null, busy: null, openAtLogin: false, switchCommand: true, gitHistory: true };

const panel = document.getElementById("panel");
const statusItem = document.getElementById("status-item");
const statusGauge = document.getElementById("status-gauge");
const hint = document.getElementById("panel-hint");

function pace(used, elapsed) {
  if (used >= 100) return "over";
  if (elapsed === null) return "under";  // window not started yet
  const lead = used - elapsed * 100;
  return lead > 5 ? "over" : lead < -5 ? "under" : "even";
}

function untilReset(elapsed, length) {
  const minutes = Math.round(((1 - elapsed) * length) / 60);
  if (minutes >= 1440) return `${Math.floor(minutes / 1440)}d ${Math.floor((minutes % 1440) / 60)}h`;
  if (minutes >= 60) return `${Math.floor(minutes / 60)}h ${minutes % 60}m`;
  return `${minutes}m`;
}

function bar(label, window, length) {
  return `
    <div class="p-bar">
      <span class="label">${label}</span>
      <span class="track">
        <span class="fill ${pace(window.used, window.elapsed)}" style="width:${window.used}%"></span>
        ${window.elapsed === null ? "" : `<span class="tick" style="left:${window.elapsed * 100}%"></span>`}
      </span>
      <span class="value">${window.used}%</span>
      ${window.elapsed === null
        ? `<span class="reset" title="The window starts with your next message">not started</span>`
        : `<span class="reset"><svg class="clock-icon" viewBox="0 0 12 12" aria-hidden="true"><circle cx="6" cy="6" r="4.8" fill="none" stroke="currentColor" stroke-width="1.1"/><path d="M6 3.4V6l1.8 1.1" fill="none" stroke="currentColor" stroke-width="1.1" stroke-linecap="round"/></svg>${untilReset(window.elapsed, length)}</span>`}
    </div>`;
}

// Same geometry as MenuBarGauge.image, in points, on a dark menu bar.
function gauge(a) {
  const barX = 52, barWidth = 24, barHeight = 3.5;
  const rows = [["5h", a.five], ["Wk", a.week]].map(([title, w], i) => {
    const mid = 0.5 + 10.5 * (i + 0.5);
    const color = w.used >= 100 ? "#ff453a" : pace(w.used, w.elapsed) === "over" ? "#ff9f0a" : "#fff";
    const fill = w.used > 0 ? Math.max(barHeight, barWidth * Math.min(w.used, 100) / 100) : 0;
    const rect = (width, attrs) =>
      `<rect x="${barX}" y="${mid - barHeight / 2}" width="${width}" height="${barHeight}" rx="${barHeight / 2}" ${attrs}/>`;
    const tickX = w.elapsed === null ? null
      : Math.min(Math.max(barX + barWidth * w.elapsed - 0.6, barX), barX + barWidth - 1.2);
    return `
      <text x="0" y="${mid + 3.35}" fill="#fff" fill-opacity=".6">${title}</text>
      <text x="${barX - 4}" y="${mid + 3.35}" fill="${color}" text-anchor="end">${w.used}%</text>
      ${rect(barWidth, 'fill="#fff" fill-opacity=".28"')}
      ${rect(fill, `fill="${color}"`)}
      ${tickX === null ? "" : `<rect x="${tickX}" y="${mid - 3.75}" width="1.2" height="7.5" fill="#fff"/>`}`;
  });
  return `<svg class="gauge" viewBox="0 0 76 22" width="76" height="22" aria-hidden="true">${rows.join("")}</svg>`;
}

function account(a) {
  const current = a.id === state.current;
  const action = !current && !state.pending && !state.busy
    ? `<button class="p-button" type="button" data-use="${a.id}">Use account</button>` : "";
  const confirm = state.pending === a.id ? `
    <div class="p-confirm">
      <p>Claude restarts signed in as ${a.email}.</p>
      <div>
        <button class="p-button plain" type="button" data-cancel>Cancel</button>
        <button class="p-button primary" type="button" data-switch="${a.id}">Switch</button>
      </div>
    </div>` : "";
  return `
    <div class="p-account${current ? " is-current" : ""}">
      <div class="p-row">
        <span class="p-mark" aria-hidden="true"></span>
        <div class="p-email">${a.email}</div>
        ${action}
      </div>
      ${confirm}
      ${bar("5h", a.five, WINDOWS.five)}
      ${bar("Week", a.week, WINDOWS.week)}
    </div>`;
}

function render(focusSelector) {
  const busy = state.busy
    ? `<div class="p-busy"><span class="spinner" aria-hidden="true"></span>Switching to ${state.busy} ...</div>` : "";
  panel.innerHTML = `
    <div class="p-header"><span class="p-title">QuotaSwap</span><span class="p-version">v${VERSION}</span><span class="p-updated">Updated just now ↻</span></div>
    ${accounts.map(account).join("")}
    ${busy}
    <label class="p-login"><input type="checkbox" data-login${state.openAtLogin ? " checked" : ""}>Open at login</label>
    <label class="p-option"><input type="checkbox" data-switch-command${state.switchCommand ? " checked" : ""}>Switch the claude command too</label>
    <label class="p-option"><input type="checkbox" data-git-history${state.gitHistory ? " checked" : ""}>Show Git history button in Claude</label>
    <div class="p-footer"><span>Add account…</span><span>Quit</span></div>
    <div class="p-credit"><a href="https://typealoud.app/?utm_source=quotaswap&amp;utm_medium=website"><img src="typealoud-icon.png" width="13" height="13" alt="">Also by the maker: TypeAloud, free voice typing ↗</a></div>`;
  const current = accounts.find((a) => a.id === state.current);
  statusGauge.innerHTML = gauge(current);
  statusItem.setAttribute("aria-label", `QuotaSwap menu. 5h ${current.five.used}% used, Week ${current.week.used}% used`);
  if (focusSelector) panel.querySelector(focusSelector)?.focus();
}

panel.addEventListener("click", (event) => {
  const target = event.target.closest("button");
  if (!target) return;
  if (target.dataset.use) {
    state.pending = target.dataset.use;
    render(`[data-switch="${state.pending}"]`);
  } else if (target.hasAttribute("data-cancel")) {
    const id = state.pending;
    state.pending = null;
    render(`[data-use="${id}"]`);
  } else if (target.dataset.switch) {
    const next = accounts.find((a) => a.id === target.dataset.switch);
    const previous = state.current;
    state.pending = null;
    state.busy = next.email;
    render();
    setTimeout(() => {
      state.busy = null;
      state.current = next.id;
      render(`[data-use="${previous}"]`);
      hint.textContent = state.switchCommand
        ? `Switched Claude and the claude command. The menu bar now shows ${next.email}'s usage.`
        : `Switched. The menu bar now shows ${next.email}'s usage.`;
    }, 1200);
  }
});

panel.addEventListener("change", (event) => {
  if (event.target.matches("[data-login]")) state.openAtLogin = event.target.checked;
  if (event.target.matches("[data-switch-command]")) state.switchCommand = event.target.checked;
  if (event.target.matches("[data-git-history]")) state.gitHistory = event.target.checked;
});

statusItem.addEventListener("click", () => {
  const open = statusItem.getAttribute("aria-expanded") !== "true";
  statusItem.setAttribute("aria-expanded", String(open));
  panel.hidden = !open;
});

document.querySelectorAll("[data-copy]").forEach((button) => {
  button.addEventListener("click", async () => {
    const text = document.getElementById(button.dataset.copy).textContent;
    try {
      await navigator.clipboard.writeText(text);
      button.textContent = "Copied";
    } catch {
      button.textContent = "Press ⌘C";
      getSelection().selectAllChildren(document.getElementById(button.dataset.copy));
    }
    setTimeout(() => { button.textContent = "Copy"; }, 1600);
  });
});

render();
