const main = document.querySelector("main");
const nav = document.querySelector("nav");
const dialog = document.querySelector("dialog");
const error = document.querySelector("#error");
const deviceLanguage = navigator.language.startsWith("ru") ? "ru" : "en";
let locale = deviceLanguage;
document.documentElement.lang = locale;
function unavailable() {
  main.innerHTML =
    '<section class="failure"><h1>Focuselle</h1><p>' +
    (locale === "ru"
      ? "Не удалось открыть приложение. Проверь подключение и повтори попытку."
      : "Couldn’t open Focuselle. Check your connection and try again.") +
    '</p><button class="primary">' +
    (locale === "ru" ? "Повторить" : "Try again") +
    "</button></section>";
  main.querySelector("button").onclick = () => location.reload();
}
const catalog = await fetch("./day.json")
  .then((response) => response.json())
  .catch((reason) => {
    unavailable();
    throw reason;
  });
const t = (key) => catalog.labels[key]?.[locale] ?? key;
const escapeHTML = (value) =>
  String(value)
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll('"', "&quot;");
const pages = ["todayTitle", "desktopPlanner", "focusTitle", "progressTitle"];
// Filled symbols for the floating bar. Negative space inherits the material behind them.
const tabs = [
  '<path d="M3 11 11 4Q12 3 13 4L21 11H19V19Q19 20 18 20H15V14H9V20H6Q5 20 5 19V11Z" stroke-width="2.4"/>',
  '<rect x="3" y="5" width="18" height="16" rx="4" fill="none" stroke-width="2.2"/><path d="M8 3V7M16 3V7M4 10H20" stroke-width="2.2"/><path d="M8 14H9M13 14H14M8 17.5H9" stroke-width="2.5"/>',
  '<path d="M10 3H14M12 3v2M19 6l1-1" stroke-width="2.4"/><circle cx="12" cy="14" r="8" fill="none" stroke-width="2.2"/><path d="M12 9V14L16 11" stroke-width="2"/>',
  '<rect x="2" y="12" width="5.6" height="9" rx="2" stroke="none"/><rect x="9.2" y="7" width="5.6" height="14" rx="2" stroke="none"/><rect x="16.4" y="3" width="5.6" height="18" rx="2" stroke="none"/>',
];
const shapes = {
  layers:
    '<path d="m3 7 9-4.5L21 7l-9 4.5zM3 12l9 4.5 9-4.5M3 17l9 4.5 9-4.5" stroke-width="2.2"/>',
  bars: tabs[3],
  timer: tabs[2],
  calendar: tabs[1],
  play: '<path stroke="none" d="M9 5.3Q7 4 7 6.7v10.6q0 2.7 2 1.4l9-5.3q2.2-1.4 0-2.8z"/>',
  target:
    '<circle cx="12" cy="12" r="9"/><circle cx="12" cy="12" r="5"/><circle cx="12" cy="12" r="1"/>',
};
const categoryPaths = {
  rest: "M20 15A9 9 0 0 1 9 4a9 9 0 1 0 11 11Z",
  move: "M13 4a1 1 0 1 1 2 0 1 1 0 1 1-2 0M5 11l2-3 5-1 4 5h4M12 7l-2 7 5 2 1 5M10 14l-2 4-5 2",
  art: "m4 16 12-12q1-1 2 0l2 2q1 1 0 2L8 20l-5 1zM14 6l4 4M4 16l4 4",
  learn: "M12 6Q7 3 3 5v14q4-2 9 1 5-3 9-1V5q-5-2-9 1v14",
  social: "M3 11A9 8 0 1 1 9 19L4 21l1-5Q3 14 3 11M8 11h.2M12 11h.2M16 11h.2",
  work: "M3 7h18v13H3zM8 7V4h8v3M3 11q9 5 18 0M12 13v2",
  home: "m3 11 9-8 9 8M5 10v10h14V10M10 20v-6h4v6",
  new: "M12 3Q13 11 21 12Q13 13 12 21Q11 13 3 12Q11 11 12 3Z",
  fun: "M9 18V6l11-2v12M9 9l11-2M9 18a3 2 0 1 1-6 0 3 2 0 1 1 6 0M20 16a3 2 0 1 1-6 0 3 2 0 1 1 6 0",
};

const categories = [...new Set(catalog.items.map((item) => item.category))];
const resources = [...new Set(catalog.items.map((item) => item.resource))];
const levels = ["low", "medium", "high"];
const windows = [5, 10, 15, 30, 45, 60, 90, 120, 180, 240, 360, 480];
const focusTimes = [5, 10, 15, 20, 25, 30, 45, 60, 90];
const scenarios = ["life", "easy", "deep"];
const minute = 60000;
const mins = (n) => n + " " + t("minute");
const day = (stamp) => new Date(stamp).toDateString();
const today = () => day(Date.now());
const media = matchMedia("(prefers-color-scheme: dark)");
let settingsOrigin = 0;
let page = 0,
  range = 7,
  kind = "all",
  showCatalog = false,
  outside = false,
  selectedDay = today();
let query = "",
  filter = "all",
  category = "all";
let db;
let state = {
  interests: [],
  resources: [],
  energy: 1,
  window: 60,

  endHour: 23,
  hidden: [],
  favorites: [],
  own: [],
  goals: [],
  habits: [],
  plans: [],
  tasks: [],
  history: [],
  language: "auto",
  theme: "darkMode",
  appearance: "ios",
  tabLabels: false,
  duration: 25,
  taskId: "",
  timer: null,
};
function storage() {
  return new Promise((resolve, reject) => {
    const open = indexedDB.open("focuselle", 1);
    open.onupgradeneeded = () => open.result.createObjectStore("day");
    open.onerror = () => reject(open.error);
    open.onsuccess = () => {
      db = open.result;
      const get = db.transaction("day").objectStore("day").get("v1");
      get.onsuccess = () => resolve(get.result);
      get.onerror = () => reject(get.error);
    };
  });
}
// Compare and write in the same IndexedDB transaction. Multiple tabs may
// otherwise overwrite newer plans or record the same timer completion twice.
const changes =
  typeof BroadcastChannel === "function"
    ? new BroadcastChannel("focuselle-day")
    : null;
let pendingWrites = 0,
  unsaved = false,
  revision = 0,
  epoch = 0;
function notice(message, retry = false) {
  error.replaceChildren(document.createTextNode(message));
  const action = document.createElement("button");
  action.textContent = retry ? copy("Повторить", "Retry") : t("doneAction");
  action.onclick = retry ? save : () => error.replaceChildren();
  error.append(action);
  error.scrollIntoView({ block: "nearest" });
}
function failedSave() {
  unsaved = true;
  notice(
    t("failed") +
      copy(
        ". Проверь свободное место и повтори сохранение.",
        ". Check available storage and retry.",
      ),
    true,
  );
}
function adopt(latest) {
  epoch++;
  state = latest;
  revision = latest.revision || 0;
  unsaved = false;
  if (choices.open) choices.close();
  if (dialog.open) dialog.close();
  render();
}
function sync() {
  if (pendingWrites || unsaved || dialog.open || choices.open || !db) return;
  const request = db.transaction("day").objectStore("day").get("v1");
  request.onsuccess = () => {
    const latest = request.result;
    if (
      !pendingWrites &&
      !unsaved &&
      !dialog.open &&
      !choices.open &&
      latest?.revision > revision
    )
      adopt(latest);
  };
}
// A reload can interrupt IndexedDB between the revision read and put.
// Keep a tab-local fallback only during navigation, never over a newer edit.
const recoveryKey = "focuselle:pending";
const pendingIDs = new Set();
window.addEventListener("pagehide", () => {
  if (!pendingWrites && !unsaved) return;
  try {
    sessionStorage.setItem(
      recoveryKey,
      JSON.stringify({
        revision,
        writes: [...pendingIDs],
        snapshot: state,
      }),
    );
  } catch {
    /* Storage may be disabled or full. */
  }
});
function interruptedSave(stored) {
  try {
    const raw = sessionStorage.getItem(recoveryKey);
    if (!raw) return;
    sessionStorage.removeItem(recoveryKey);
    const pending = JSON.parse(raw);
    if (
      pending.revision === revision ||
      pending.writes.includes(stored?.writeID)
    )
      return pending.snapshot;
  } catch {
    /* The database remains authoritative. */
  }
}
function save() {
  const generation = epoch;
  try {
    const snapshot = structuredClone(state);
    snapshot.writeID = crypto.randomUUID();
    const tx = db.transaction("day", "readwrite");
    const store = tx.objectStore("day");
    const read = store.get("v1");
    pendingIDs.add(snapshot.writeID);
    pendingWrites++;
    document.documentElement.dataset.saving = "true";
    let conflict;
    read.onsuccess = () => {
      if (generation !== epoch) return;
      if ((read.result?.revision || 0) !== revision) {
        conflict = read.result;
        return;
      }
      snapshot.revision = revision + 1;
      store.put(snapshot, "v1");
      tx.commit?.();
    };
    tx.onabort = () => {
      pendingIDs.delete(snapshot.writeID);
      if (!--pendingWrites) delete document.documentElement.dataset.saving;
      if (generation === epoch) failedSave();
    };
    tx.oncomplete = () => {
      pendingIDs.delete(snapshot.writeID);
      if (!--pendingWrites) delete document.documentElement.dataset.saving;
      if (generation !== epoch) return;
      if (conflict) {
        adopt(conflict);
        notice(
          copy(
            "Другая вкладка изменила данные. Загружена свежая версия. Повтори последнее действие.",
            "Data changed in another tab. The latest version is loaded. Repeat your last action.",
          ),
        );
        return;
      }
      revision = state.revision = snapshot.revision;
      if (unsaved) error.replaceChildren();
      unsaved = false;
      changes?.postMessage(revision);
    };
  } catch {
    failedSave();
  }
}

const all = () => [...state.own, ...catalog.items];
const title = (item) => escapeHTML(item.name || t(item.id));
const button = (action, label, style = "", disabled = false) =>
  '<button type="button" class="' +
  style +
  '" data-action="' +
  action +
  '" ' +
  (disabled ? "disabled" : "") +
  ">" +
  label +
  "</button>";
function picker(key, label, values, current, format = t) {
  const selected = values.includes(current) ? current : values[0];
  const name = key === "resource" ? copy("Ресурсы", "Resources") : t(label);
  const symbol =
    page === 4
      ? {
          window: "clock",
          appearance: "layers",
          theme: "contrast",
          language: "globe",
        }[key]
      : { taskId: "check", duration: "clock" }[key];
  const options = values
    .map(
      (value) =>
        `<option value="${escapeHTML(value)}" ${value === selected ? "selected" : ""}>${format(value)}</option>`,
    )
    .join("");
  // The form value lives in the select. Only the button opens the chooser.
  return `<div class="picker">
 <span>${symbol ? icon(symbol) : ""}${name}</span>
 <button type="button" data-picker="${key}" aria-haspopup="dialog" aria-label="${name} · ${format(selected)}"><span>${format(selected)}</span>${icon("arrow")}</button>
 <select hidden name="${key}" aria-label="${name}">${options}</select>
 </div>`;
}
const choices = document.querySelector("#choices");
function openChoices(trigger, keyboard) {
  const field = trigger.nextElementSibling;
  const options = Array.from(field.options);
  const time = ["duration", "minutes"].includes(field.name);
  choices.classList.toggle("time-grid", time);
  const searchable = !time && options.length > 10;
  choices.innerHTML = `<div class="choice-head"><h2 id="choice-title" tabindex="-1" autofocus>${escapeHTML(field.getAttribute("aria-label"))}</h2>
 ${iconButton("closeChoices", "close", t("cancelItem"), "round")}</div>
 ${searchable ? `<input type="search" aria-label="${t("search")}" placeholder="${t("search")}">` : ""}
 <div class="choice-list"></div><p hidden>${copy("Ничего не найдено. Измени запрос.", "No matches. Try a different search.")}</p>`;
  const list = choices.querySelector(".choice-list");
  const search = choices.querySelector("input");
  function populate() {
    const needle = (search?.value || "").trim().toLowerCase();
    list.innerHTML = options
      .filter((o) => o.text.toLowerCase().includes(needle))
      .map(
        (o) =>
          `<button type="button" aria-pressed="${o.selected}" data-index="${o.index}"><span>${escapeHTML(o.text)}</span>${o.selected && !time ? icon("check") : ""}</button>`,
      )
      .join("");
    choices.querySelector("p").hidden = !!list.childElementCount;
    list.scrollTop = 0;
  }
  if (search) search.oninput = populate;
  choices.onclick = (event) => {
    const option = event.target.closest("[data-index]");
    if (option) {
      field.selectedIndex = Number(option.dataset.index);
      const value = field.selectedOptions[0].text;
      trigger.firstElementChild.textContent = value;
      trigger.setAttribute(
        "aria-label",
        field.getAttribute("aria-label") + " · " + value,
      );
      choices.close();
      field.dispatchEvent(new Event("change", { bubbles: true }));
    } else if (event.target.closest("button")) choices.close();
  };
  choices.onkeydown = (event) => {
    const steps = time
      ? { ArrowUp: -3, ArrowDown: 3, ArrowLeft: -1, ArrowRight: 1 }
      : { ArrowUp: -1, ArrowDown: 1 };
    if (!steps[event.key] && !["Home", "End"].includes(event.key)) return;
    if (event.target === search && event.key !== "ArrowDown") return;
    const items = [...list.children];
    if (!items.length) return;
    event.preventDefault();
    const index = items.indexOf(document.activeElement);
    const next =
      event.key === "Home"
        ? 0
        : event.key === "End"
          ? items.length - 1
          : index + steps[event.key];
    items[Math.max(0, Math.min(next, items.length - 1))].focus();
  };
  choices.onclose = () => {
    if (keyboard)
      (trigger.isConnected
        ? trigger
        : main.querySelector('[data-picker="' + field.name + '"]')
      )?.focus({ preventScroll: true });
  };
  populate();
  choices.showModal();
  const active = list.querySelector('[aria-pressed="true"]');
  if (keyboard) active?.focus({ preventScroll: true });
  active?.scrollIntoView({ block: "nearest" });
}
function context() {
  return (
    '<div class="actions">' +
    picker("energy", "energy", [0, 1, 2], state.energy, (i) => t(levels[i])) +
    picker("window", "available", windows, state.window, mins) +
    (available() === 0 ? "<p>" + t("noTime") + "</p>" : "") +
    "</div>"
  );
}
function available() {
  return Math.min(state.window, agenda().free);
}
function candidates() {
  const budget = available();
  const recent = state.history.slice(-4).map((entry) => entry.item?.id);
  const score = (item) =>
    4 * state.interests.includes(item.category) +
    2 * state.favorites.includes(item.id) +
    3 * Number(item.energy === state.energy) +
    Number(item.minutes >= budget / 3) -
    10 * recent.includes(item.id);
  return all()
    .filter(
      (item) =>
        item.minutes <= budget &&
        item.energy <= state.energy &&
        (item.resource === "none" || state.resources.includes(item.resource)) &&
        !state.hidden.includes(item.id),
    )
    .sort((a, b) => score(b) - score(a));
}
const symbols = {
  ...categoryPaths,
  compass: "M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0M16 8l-2.8 5.2L8 16l2.8-5.2z",
  globe:
    "M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0M3 12h18M12 3c-5 5-5 13 0 18 5-5 5-13 0-18",
  contrast: "M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0M12 3v18M15 5v14M18 7v10",
  dock: "M5 5h14q3 0 3 3v8q0 3-3 3H5q-3 0-3-3V8q0-3 3-3M6 14h1m4.5 0h1m4.5 0h1",
  refresh:
    "M20 5v5h-5M4 19v-5h5M20 10a8.3 8.3 0 0 0-15-3M4 14a8.3 8.3 0 0 0 15 3",
  heart: "M12 20 4 12C-1 6 7 0 12 6c5-6 13 0 8 6z",
  phone: "M7 3h10v18H7zM11 18h2",
  outside: "M12 3 5 12h3l-4 5h16l-4-5h3zM12 17v4",
  paper: "M5 3h10l4 4v14H5zM14 3v5h5M9 12h6M9 16h6",
  book: categoryPaths.learn,
  screen: "M3 4h18v13H3zM12 17v3M8 20h8",
  kitchen: "M3 9h18M5 9v8q0 3 3 3h8q3 0 3-3V9M7 5h10M11 3h2",
  tick: "m5 12 4.5 4.5L19 7",
  minus: "M5 12h14",
  plus: "M5 12h14M12 5v14",
  sliders:
    "M3 7h5m5 0h8M3 17h10m5 0h3M13 7a2.5 2.5 0 1 1-5 0 2.5 2.5 0 1 1 5 0M18 17a2.5 2.5 0 1 1-5 0 2.5 2.5 0 1 1 5 0",
  clock: "M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0M12 6v6H8",

  search: "M17 10a7 7 0 1 1-14 0 7 7 0 1 1 14 0M15 15l6 6",
  close: "m6 6 12 12M6 18 18 6",

  check: "M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0m-13 0 3 3 5-6",
  arrow: "m9 6 6 6-6 6",
};
function icon(name) {
  return `<svg class="${name}" viewBox="0 0 24 24" aria-hidden="true">${shapes[name] || `<path d="${symbols[name]}"/>`}</svg>`;
}

function recentDays(count) {
  const now = new Date();
  return Array.from({ length: count }, (_, i) =>
    day(
      new Date(
        now.getFullYear(),
        now.getMonth(),
        now.getDate() - count + 1 + i,
      ),
    ),
  );
}

const copy = (a, b) => (locale === "ru" ? a : b);
const dateText = (date) =>
  new Date(date).toLocaleDateString(locale, { day: "numeric", month: "long" });

const busy = () => Boolean(state.timer || state.active);
const atTime = (date, time) => {
  const [hour, min] = time.split(":").map(Number);
  return new Date(date).setHours(hour, min, 0, 0);
};
const endOfDay = (date) =>
  new Date(date).setHours(state.endHour, state.endMinute || 0, 0, 0);
const onDay = (date) =>
  state.plans
    .filter((p) => p.date === date)
    .sort((a, b) => (a.time || "25:00").localeCompare(b.time || "25:00"));
const startOf = (p) => atTime(p.date, p.time);
const endOf = (p) => startOf(p) + p.item.minutes * minute;
function agenda() {
  const now = Date.now();
  const open = onDay(today()).filter(
    (p) => !p.done && p.id !== state.active?.planID,
  );
  const current = open.find(
    (p) => p.time && startOf(p) <= now && now < endOf(p),
  );
  const upcoming = open.find((p) => p.time && startOf(p) > now);
  const until = upcoming
    ? Math.min(startOf(upcoming), endOfDay(today()))
    : endOfDay(today());
  const free = current ? 0 : Math.max(0, Math.ceil((until - now) / minute));
  const choice = current || open.find((p) => !p.time && p.item.minutes <= free);
  return { current, upcoming, choice, free, open };
}
function timeText(ms) {
  const n = Math.floor(ms / minute);
  if (n < 60) return mins(n);
  return (
    Math.floor(n / 60) + copy(" ч", " h") + (n % 60 ? " " + mins(n % 60) : "")
  );
}
const addAction = (action, label) =>
  button(action, icon("plus") + label, "workspace-action");
const iconButton = (action, name, label, style = "round") =>
  button(action, icon(name), style).replace(
    "<button",
    '<button aria-label="' + label + '"',
  );
const sum = (values) => values.reduce((a, b) => a + b, 0);
function change(value, previous, description) {
  if (!previous || !value) return "";
  const percent = Math.round(((value - previous) * 100) / previous);
  if (!percent || Math.abs(percent) > 999) return "";
  return `<span class="delta ${percent > 0 ? "gain" : ""}" title="${description}"><span class="sr">${description} </span>${percent > 0 ? "+" : "−"}${Math.abs(percent)}%</span>`;
}
function trendCurve(weeks) {
  const peak = Math.max(1, ...weeks);
  const y = weeks.map((v) => 50 - (42 * v) / peak);
  let path = "M0 " + y[0];
  for (let i = 1; i < weeks.length; i++) {
    const x = i * 20;
    path += ` C${x - 12} ${y[i - 1]} ${x - 8} ${y[i]} ${x} ${y[i]}`;
  }
  return `<svg aria-hidden="true" viewBox="0 0 140 56" preserveAspectRatio="none">
 <defs><linearGradient id="fade" x2="0" y2="1"><stop stop-color="currentColor" stop-opacity=".5"/><stop offset="1" stop-color="currentColor" stop-opacity=".15"/></linearGradient></defs>
 <path stroke="none" fill="url(#fade)" d="${path} L140 56H0Z"/><path vector-effect="non-scaling-stroke" d="${path}"/></svg>`;
}
function overview() {
  const dates = recentDays(56);
  const totals = new Map(
    dates.map((date) => [
      date,
      { focus: 0, activity: 0, count: 0, logged: false },
    ]),
  );
  for (const e of state.history) {
    const bucket = totals.get(day(e.start));
    if (!bucket) continue;
    if (e.focus) bucket.focus += e.elapsed;
    else {
      bucket.activity += e.elapsed;
      bucket.count++;
      bucket.logged = true;
    }
  }
  const days = [...totals.values()];
  const daily = days.map((v) => v.activity + v.focus);
  const month = days.slice(-30);
  const week = daily.slice(-7);
  const weeks = Array.from({ length: 8 }, (_, i) =>
    sum(days.slice(i * 7, i * 7 + 7).map((d) => d.focus)),
  );
  const now = days.at(-1),
    yesterday = days.at(-2);
  const stat = (name, value, label, action, prior) =>
    button(
      action,
      icon(name) +
        change(
          value,
          prior,
          copy("К итогу вчерашнего дня", "Compared with yesterday"),
        ) +
        "<strong>" +
        value +
        "</strong><small>" +
        label +
        "</small>",
    );
  const maximum = Math.max(...week, 1);
  const weekTotal = sum(week);
  const daysActive = month.filter((v) => v.activity + v.focus > 0).length;
  return `<div class="dashboard">
 <div class="metrics">
 ${stat("layers", now.count, t("library"), "report:activity", yesterday.count)}
 ${stat("timer", Math.floor(now.focus / minute), copy("Фокус, мин", "Focus, min"), "report:focus", Math.floor(yesterday.focus / minute))}
 ${stat("clock", Math.floor(daily.at(-1) / minute), copy("Всего, мин", "Total, min"), "report:all", Math.floor(daily.at(-2) / minute))}
 </div>
 <button class="month" data-action="report:30">
 <span>${copy("Последние 30 дней", "Last 30 days")}<span>${daysActive} / 30 ${icon("arrow")}</span></span>
 <span class="cells" aria-hidden="true">${month.map((v) => `<i class="${v.activity + v.focus ? "filled" : v.logged ? "logged" : ""}"></i>`).join("")}</span></button>
 <div class="trends">
 <button class="curve" data-action="report:56">
 <small>${icon("timer")}${t("focusTitle")}</small><small>${copy("За 8 недель", "Last 8 weeks")}</small>
 <strong>${timeText(sum(weeks))}</strong>
 ${sum(weeks) ? trendCurve(weeks) : emptyChart()}
 </button>
 <button data-action="report:7">
 <small>${icon("bars")}${copy("За 7 дней", "Last 7 days")}</small><small>${copy("Минуты по дням", "Minutes per day")}</small>
 <span class="total"><strong>${timeText(weekTotal)}</strong>${change(weekTotal, sum(daily.slice(-14, -7)), copy("К предыдущим 7 дням", "Compared with the previous 7 days"))}</span>
 <span class="bars-week" aria-hidden="true">${week.map((v, i) => `<span><b>${v >= minute && v < 1000 * minute ? Math.floor(v / minute) : ""}</b><i style="height:${Math.max(3, (26 * v) / maximum)}px"></i>${new Date(dates.at(i - 7)).toLocaleDateString(locale, { weekday: "narrow" })}</span>`).join("")}</span>
 </button></div></div>`;
}
function emptyChart() {
  return `<span class="empty-curve">${copy("Пока нет сессий", "No sessions yet")}</span>`;
}

// The same activity record can count toward a goal and a habit without
// creating another time entry. Manual habit checks never contribute minutes.
function goals(count = 1) {
  const days = recentDays(count);
  const totals = new Map();
  for (const entry of state.history) {
    if (!days.includes(day(entry.start))) continue;
    const id = entry.focus ? "focusTitle" : entry.item.id;
    totals.set(id, (totals.get(id) || 0) + entry.elapsed);
  }
  const rows = state.goals
    .map(({ item, target }) => {
      const actual = totals.get(item.id) || 0;
      const limit = target * count;
      return button(
        "goal:" + item.id,
        `<span>${title(item)}${icon("arrow")}</span>
 <span><strong>${timeText(actual)}</strong><small>${copy("из", "of")} ${timeText(limit * minute)}</small></span>
 <span class="meter"><i style="width:${Math.min(100, (100 * actual) / (limit * minute))}%"></i></span>`,
        "goal",
      );
    })
    .join("");
  return `<section class="goals"><div class="row"><h2 class="grow">${t(count === 1 ? "desktopDailyGoals" : "progressGoals")}</h2>${addAction("newGoal", t("addTaskWeb"))}</div>${rows || "<p>" + copy("Выбери занятие и задай дневную норму.", "Choose an activity and set a daily target.") + "</p>"}</section>`;
}
function goalForm(id) {
  const goal = state.goals.find((g) => g.item.id === id);
  const items = goal
    ? [goal.item]
    : [{ id: "focusTitle" }, ...all()].filter(
        (item) => !state.goals.some((g) => g.item.id === item.id),
      );
  if (!items.length)
    return show(
      "<h2>" +
        t("progressGoals") +
        "</h2><p>" +
        copy(
          "Для всех занятий уже есть цели. Можно изменить существующую цель.",
          "All activities already have a goal. Edit an existing goal instead.",
        ) +
        "</p>",
    );
  const selected = items.find((i) => i.id === id) || items[0];
  show(`<h2>${goal ? title(goal.item) : copy("Новая цель", "New goal")}</h2>
 <form id="goal" class="stack">
 ${
   goal
     ? `<input type="hidden" name="activity" value="${id}">`
     : picker(
         "activity",
         "desktopPlannerActivity",
         items.map((item) => item.id),
         selected.id,
         (key) => title(items.find((i) => i.id === key)),
       )
 }
 <label>${copy("Минут в день", "Minutes per day")}<input name="target" type="number" inputmode="numeric" min="1" max="1440" value="${goal?.target || 30}" required></label>
 <button class="primary">${t("saveItem")}</button></form>
 ${goal ? button("removeGoal:" + id, copy("Убрать цель", "Remove goal")) : ""}`);
}
function habits() {
  if (!state.habits.length) return "";
  const days = recentDays(7);
  return `<section class="habits"><h2>${t("desktopHabits")}</h2>${state.habits
    .map(({ item, checks }) => {
      const automatic = new Set(
        state.history
          .filter((e) => !e.focus && e.item.id === item.id)
          .map((e) => day(e.start)),
      );
      const marked = checks.includes(today());
      return `<div class="row"><div class="grow">${title(item)}<div class="dots">${days.map((date) => `<i title="${dateText(date)}" class="${automatic.has(date) || checks.includes(date) ? "filled" : ""}"></i>`).join("")}</div></div>
 <button class="round" data-action="checkHabit:${item.id}" aria-label="${t(marked ? "desktopHabitUndo" : "desktopHabitCheck")} · ${title(item)}" aria-pressed="${marked || automatic.has(today())}" ${automatic.has(today()) ? "disabled" : ""}>${icon("check")}</button>
 ${iconButton("habit:" + item.id, "minus", t("desktopHabitRemove"))}</div>`;
    })
    .join("")}</section>`;
}

function todayView() {
  const { choice: planned, open, upcoming } = agenda();
  const task = state.tasks.find((task) => task.id === state.taskId);
  const item = state.active?.item ||
    state.timer?.item ||
    planned?.item ||
    task || { id: "focusTitle" };
  const duration = planned
    ? planned.time
      ? Math.ceil((endOf(planned) - Date.now()) / minute)
      : planned.item.minutes
    : state.duration;
  const action = planned ? "start:" + planned.id : "run";
  const note = state.active
    ? t("activityRunning")
    : state.timer
      ? t("focusTimeLabel")
      : planned
        ? [t("planNext"), t(item.category)].join(" · ")
        : upcoming
          ? upcoming.time + " · " + title(upcoming.item)
          : copy("Сессия концентрации", "Focus session");
  const chips = `<div class="chips"><span>${icon("clock")}${mins(duration)}</span>
 <span>${icon("calendar")}${copy("В плане", "Planned")} · ${open.length}</span></div>`;
  return `<div class="split"><div><section class="hero">
 <div class="topline"><h1>${t("todayTitle")} · ${navigator.onLine ? dateText(Date.now()) : copy("Без сети", "Offline")}</h1>${iconButton("go:4", "sliders", t("preferences"), "quiet")}</div>
 <h2>${busy() ? title(item) : button("choose", `<svg class="dash" aria-hidden="true"><rect width="100%" height="100%" rx="14"/></svg>${title(item)}`, "swap")}</h2>
 <p>${note}</p>
 ${busy() ? `<div class="timer" id="${state.timer ? "digits" : "activityTime"}"></div>` : chips}
 ${state.active ? button("finish", t("finish"), "primary") : state.timer ? button("go:2", copy("Открыть таймер", "Open timer"), "primary") : button(action, icon("play") + (planned ? t("startItem") : t("focusNow")), "primary")}
 </section>${overview()}</div>
 <div>${planList(today(), true)}${goals()}${habits()}${todayTasks()}</div></div>`;
}
function planList(date, home = false) {
  const plans = onDay(date);
  return `<section class="queue ${home ? "home-queue" : ""}">
 <div class="row"><h2 class="grow">${home ? button("go:1", icon("calendar") + t("desktopPlannerToday") + icon("arrow"), "quiet") : dateText(date)}</h2>
 ${home ? button("outside", icon("compass") + t("desktopHistorySpontaneous"), "workspace-action", busy()) : ""}</div>
 ${
   plans.length
     ? plans
         .map((p) => {
           const running = p.id === state.active?.planID;
           const late = p.time && endOf(p) <= Date.now();
           const status = running
             ? t("activityRunning")
             : p.done
               ? t("doneAction")
               : late
                 ? t("dayMissed")
                 : p.time
                   ? t("desktopPlannerTimed")
                   : t("desktopPlannerNoTime");
           return button(
             "planItem:" + p.id,
             `<span class="entry-time">${p.time || icon(p.item.category)}</span><span class="grow">${title(p.item)}<small>${status} · ${mins(p.done ? p.actual : p.item.minutes)}</small></span>${icon(p.done ? "check" : "arrow")}`,
             "entry",
           );
         })
         .join("")
     : `<p>${home ? copy("Выбери занятия в планировщике.", "Choose activities in Planner.") : copy("Добавь занятия и назначь время, если оно важно.", "Add activities and set a start time if needed.")}</p>`
 }
 ${home ? "" : button("catalog", icon("plus") + t("desktopPlannerAdd"), "primary")}
 </section>`;
}
function planner() {
  const around = new Date(selectedDay);
  const dates = Array.from({ length: 7 }, (_, i) =>
    day(new Date(around).setDate(around.getDate() + i - 3)),
  );
  const scheduled = onDay(selectedDay);
  const completed = scheduled.filter((p) => p.done).length;
  return `<section class="calendar-card"><div class="weekstrip">${dates.map((d, i) => button("date:" + i, `<small>${new Date(d).toLocaleDateString(locale, { weekday: "narrow" })}</small>${new Date(d).getDate()}`, i === 3 ? "primary" : "").replace("<button", `<button aria-label="${dateText(d)}" aria-pressed="${i === 3}" data-has-plan="${onDay(d).length > 0}"`)).join("")}</div>
 <div class="calendar-summary"><span>${icon("check")}${copy("Готово", "Done")} · ${completed} / ${scheduled.length}</span><span>${icon("clock")}${timeText(sum(scheduled.map((p) => p.item.minutes)) * minute)}</span></div></section>
 ${selectedDay !== today() ? button("date:today", t("todayTitle"), "quiet") : ""}
 ${planList(selectedDay)}`;
}
function choose() {
  const { choice } = agenda();
  show(
    "<h2>" +
      t("desktopCatalogChoose") +
      "</h2>" +
      (choice
        ? button(
            "start:" + choice.id,
            title(choice.item) + " · " + t("planNext"),
          )
        : "") +
      button(
        "go:2",
        icon("timer") + t("focusTitle") + " · " + mins(state.duration),
      ) +
      button(
        "outside",
        icon("compass") + t("desktopHistorySpontaneous"),
        "workspace-action",
      ) +
      button("go:1", t("desktopPlanner")),
  );
}
function planItem(p) {
  const running = state.active?.planID === p.id;
  const canStart =
    !busy() &&
    p.date === today() &&
    (p.time ? agenda().current === p : p.item.minutes <= agenda().free);
  show(
    `<h2>${title(p.item)}</h2><p>${dateText(p.date)} · ${p.time || t("desktopPlannerNoTime")} · ${mins(p.done ? p.actual : p.item.minutes)}</p>` +
      (running
        ? button("go:0", t("activityRunning"))
        : p.done
          ? ""
          : (canStart
              ? button("start:" + p.id, t("startItem"), "primary")
              : "") +
            (new Date(p.date) <= Date.now()
              ? button("log:" + p.id, t("taskTimeEntry"))
              : "") +
            button("schedule:" + p.id, t("desktopPlannerSetTime")) +
            button("remove:" + p.id, t("desktopPlannerRemove"))),
  );
}
function schedule(p) {
  const date = new Date(p.date);
  const iso = [date.getFullYear(), date.getMonth() + 1, date.getDate()]
    .map((n) => String(n).padStart(2, "0"))
    .join("-");
  show(`<h2>${title(p.item)}</h2><form class="stack" id="schedule" data-id="${p.id}">
 <label>${t("desktopPlannerDate")}<input type="date" name="date" required value="${iso}"></label>
 <label>${t("desktopPlannerStart")}<input type="time" name="time" value="${p.time || ""}"></label>
 <p>${copy("Оставь время пустым для гибкого плана.", "Leave the time blank for a flexible plan.")}</p>
 <p role="alert" id="conflict"></p><button class="primary">${t("saveItem")}</button></form>`);
}
function logPlan(p) {
  show(`<h2>${title(p.item)}</h2><form id="log" class="stack" data-id="${p.id}"><p>${t("desktopMVPLogDetail")}</p>
 <label>${t("desktopGoalTimeMinutes")}<input type="number" inputmode="numeric" name="minutes" min="0" max="1440" required value="${p.item.minutes}"></label>
 <button class="primary">${t("saveItem")}</button></form>`);
}

function todayTasks() {
  return (
    `<section class="today-tasks"><div class="row"><h2 class="grow">${t("taskList")}</h2>${addAction("newTask", t("addTaskWeb"))}</div>` +
    (state.tasks.length
      ? state.tasks
          .map(
            (task) =>
              '<div class="row"><label class="grow">' +
              '<input type="checkbox" name="taskDone" value="' +
              task.id +
              '"' +
              (task.done ? " checked" : "") +
              "><span>" +
              title(task) +
              "</span></label>" +
              (!task.done
                ? button("taskFocus:" + task.id, t("focusTitle"), "quiet")
                : "") +
              "</div>",
          )
          .join("")
      : "") +
    "</section>"
  );
}
function rows() {
  const plans = onDay(selectedDay);
  const { free } = agenda();
  const items = (filter === "match" ? candidates() : all()).filter(
    (i) =>
      (category === "all" || i.category === category) &&
      (filter !== "saved" || state.favorites.includes(i.id)) &&
      (filter !== "mine" || i.name) &&
      (i.name || t(i.id)).toLowerCase().includes(query.toLowerCase()),
  );
  return (
    items
      .map((item) => {
        const added = plans.find((p) => p.item.id === item.id && !p.done);
        const canRun = !busy() && item.minutes <= free;
        const action = outside
          ? "begin:" + item.id
          : added
            ? "planItem:" + added.id
            : "add:" + item.id;
        const name = outside ? "play" : added ? "check" : "plus";
        const label = outside
          ? t("startItem")
          : added
            ? t("desktopCatalogAdded")
            : t("desktopPlannerAdd");
        return `<div class="row">${button("detail:" + item.id, icon(item.category) + "<span>" + title(item) + "<small>" + t(item.category) + " · " + mins(item.minutes) + "</small></span>", "grow quiet")}
 <button class="catalog-action" data-action="${action}" aria-label="${label} · ${title(item)}" ${outside && !canRun ? "disabled" : ""}>${icon(name)}</button></div>`;
      })
      .join("") ||
    "<p>" +
      copy(
        "Ничего не найдено. Измени запрос или фильтр.",
        "No matches. Change your search or filters.",
      ) +
      "</p>"
  );
}
function detail(item) {
  const saved = state.favorites.includes(item.id);
  show(
    "<h2>" +
      title(item) +
      "</h2><p>" +
      escapeHTML(item.detail || "") +
      "</p><p>" +
      [
        t(item.category),
        mins(item.minutes),
        t(levels[item.energy]),
        t(item.resource),
      ].join(" · ") +
      "</p>" +
      (outside
        ? ""
        : button("add:" + item.id, t("desktopCatalogAdd"), "primary") +
          button("scheduleNew:" + item.id, t("desktopCatalogSchedule"))) +
      button(
        "begin:" + item.id,
        t("desktopHistorySpontaneous"),
        outside ? "primary" : "",
        busy() || item.minutes > agenda().free,
      ) +
      button("goal:" + item.id, t("progressGoals")) +
      button(
        "habit:" + item.id,
        t(
          state.habits.some((h) => h.item.id === item.id)
            ? "desktopHabitRemove"
            : "desktopHabitAdd",
        ),
      ) +
      button("favorite:" + item.id, (saved ? "✓ " : "") + t("saved")) +
      button(
        "hide:" + item.id,
        copy("Скрыть из подбора", "Hide from suggestions"),
        "",
        state.hidden.includes(item.id),
      ) +
      (item.name
        ? button("edit:" + item.id, t("editItem")) +
          button("confirm:" + item.id, t("deleteItem"))
        : ""),
  );
}
// Same 24 contours and eight-second cycle as FocusWave in TimerViews.swift.
const reduceMotion = matchMedia("(prefers-reduced-motion: reduce)");
let waveFrame,
  wavePhase = 0;
function drawWave() {
  cancelAnimationFrame(waveFrame);
  const canvas = main.querySelector(".dial canvas");
  if (!canvas) return;
  const ctx = canvas.getContext("2d");
  const scale = Math.min(3, window.devicePixelRatio || 1);
  canvas.width = canvas.height = Math.round(326 * scale);
  ctx.scale(scale, scale);
  ctx.translate(163, 163);
  ctx.lineWidth = 0.85;
  ctx.strokeStyle = getComputedStyle(canvas).color;
  const paused = state.timer && !state.timer.until;
  let last;
  function paint(time) {
    if (last !== undefined && time - last < 32) {
      waveFrame = requestAnimationFrame(paint);
      return;
    }
    if (last !== undefined) wavePhase += ((time - last) * Math.PI) / 4000;
    last = time;
    ctx.clearRect(-163, -163, 326, 326);
    for (let layer = 0; layer < 24; layer++) {
      const t = layer / 23;
      ctx.beginPath();
      for (let step = 0; step < 180; step++) {
        const a = (step * Math.PI) / 90;
        const r =
          143 +
          9 * Math.sin(a * 3 + wavePhase + t * 3.8) +
          3 * Math.cos(5 * a - wavePhase + t * 2) +
          12 * (t - 0.5);
        ctx.lineTo(r * Math.cos(a), r * Math.sin(a));
      }
      ctx.closePath();
      ctx.globalAlpha = 0.13 + 0.22 * t;
      ctx.stroke();
    }
    if (!paused && !reduceMotion.matches)
      waveFrame = requestAnimationFrame(paint);
  }
  paint(performance.now());
}
reduceMotion.addEventListener("change", drawWave);

function focus() {
  const timer = state.timer;
  return `<section class="focus">
 <div class="dial"><canvas aria-hidden="true"></canvas>
 <div class="timer" ${timer ? 'id="digits"' : ""}>${digits(state.duration * minute)}</div>
 <small>${timer ? (timer.until ? t("focusTimeLabel") : t("pauseItem")) : t("focusTitle")}</small></div>
 ${timer ? "<h2>" + title(timer.item) + "</h2>" : ""}
 ${
   timer
     ? button(
         "pause",
         timer.until ? t("pauseItem") : copy("Продолжить", "Resume"),
         "primary",
       ) + button("stop", t("finish"))
     : `${tasks()}
 ${button("run", icon("play") + t("focusNow"), "primary", busy())}
 ${state.active ? button("go:0", t("activityRunning")) : ""}
`
 }
 </section>${historyList(state.history.filter((e) => e.focus && day(e.start) === today()))}`;
}
function historyList(records) {
  if (!records.length) return "";
  return (
    '<section class="history">' +
    records
      .slice()
      .sort((a, b) => b.start - a.start)
      .map(
        (e) =>
          `<div class="row"><div class="grow">${title(e.item)}<small>${dateText(e.start)} · ${e.focus ? t("focusTitle") : t(e.planID ? "desktopHistoryPlanned" : "desktopHistorySpontaneous")}${e.manual ? " · " + t("desktopGoalTimeManual") : ""}</small></div>${e.elapsed < minute ? digits(e.elapsed) : timeText(e.elapsed)}</div>`,
      )
      .join("") +
    "</section>"
  );
}
function entriesFor(dates) {
  return state.history.filter(
    (e) =>
      dates.includes(day(e.start)) &&
      (kind === "all" || (kind === "focus" ? e.focus : !e.focus)),
  );
}
function comparison(records) {
  if (range !== 1 && range !== 7) return "";
  const previous = entriesFor(recentDays(2 * range).slice(0, range));
  const count = kind === "activity" && range === 1;
  const measure = (list) =>
    count ? list.length : sum(list.map((e) => e.elapsed));
  const current = measure(records),
    prior = measure(previous);
  if (!current || !prior) return "";
  const period =
    range === 1
      ? copy("Вчера", "Yesterday")
      : copy("Предыдущие 7 дней", "Previous 7 days");
  const metric = (n) => (count || range === 7 ? n : Math.floor(n / minute));
  return `<small class="comparison">${count ? t("library") + " · " + current + " · " : ""}${period} · ${count ? prior : timeText(prior)} ${change(metric(current), metric(prior), period)}</small>`;
}
function progress() {
  const days = recentDays(range);
  const records = entriesFor(days);
  const total = (list) => list.reduce((sum, e) => sum + e.elapsed, 0);
  const values = days.map((date) =>
    total(records.filter((e) => day(e.start) === date)),
  );
  const max = Math.max(1, ...values);
  const segments = [1, 7, 30, 56]
    .map((n) =>
      button(
        "range:" + n,
        n === 1
          ? t("todayTitle")
          : n === 56
            ? copy("8 нед.", "8 wk")
            : t(n === 7 ? "week" : "month"),
        range === n ? "selected" : "",
      ),
    )
    .join("");
  return `<section class="report"><div class="segments">${segments}</div>
 ${picker("kind", "category", ["all", "activity", "focus"], kind, (k) => t({ all: "all", activity: "library", focus: "focusTitle" }[k]))}
 <h2>${timeText(total(records))}</h2>
 ${comparison(records)}
 <div class="chart ${range === 7 ? "week-chart" : ""}" ${!total(records) || range === 1 ? "hidden" : ""}>${values.map((v, i) => `<div role="img" data-minutes="${v ? Math.floor(v / minute) : ""}" aria-label="${dateText(days[i])} · ${timeText(v)}" style="height:${(v / max) * 100}%" class="${v ? "recorded" : ""}"></div>`).join("")}</div>
 ${range === 7 && total(records) ? `<div class="week-legend" aria-hidden="true">${days.map((d) => `<span>${new Date(d).toLocaleDateString(locale, { weekday: "short" })}</span>`).join("")}</div>` : ""}
 <div class="actions" ${!total(records) || range === 1 ? "hidden" : ""}><small class="grow">${dateText(days[0])}</small><small>${t("todayTitle")}</small></div>
 ${range === 30 && kind === "all" && records.length ? `<small>${copy("Дней с учтённым временем", "Days with time logged")} · ${values.filter(Boolean).length} / 30</small>` : ""}
 ${
   records.length
     ? ["desktopHistoryPlanned", "desktopHistorySpontaneous", "focusTitle"]
         .map((key, i) => {
           const subset = records.filter(
             (e) => (e.focus ? 2 : e.planID ? 0 : 1) === i,
           );
           return subset.length
             ? `<div class="row"><div class="grow">${t(key)}</div>${timeText(total(subset))}</div>`
             : "";
         })
         .join("")
     : "<p>" +
       copy("За этот период записей нет.", "No entries for this period.") +
       "</p>"
 }</section>${kind === "all" ? goals(range) : ""}${historyList(records)}`;
}
let updateAvailable = false;
function updateMessage() {
  return copy(
    "Доступна новая версия. Закрой все окна Focuselle и открой приложение снова.",
    "Update available. Close all Focuselle windows and reopen the app.",
  );
}
const presets = { easy: 5, life: 25, deep: 45 };
const preferenceValues = {
  interests: categories,
  resources: resources.filter((key) => key !== "none"),
};
function listTitle(key) {
  return key === "interests" ? t(key) : copy("Ресурсы", "Resources");
}
function editList(key) {
  const labels = preferenceValues[key]
    .map(
      (value) =>
        `<label>${icon(value)}<span class="grow">${t(value)}</span><input type="checkbox" name="${key}" value="${value}" ${state[key].includes(value) ? "checked" : ""}></label>`,
    )
    .join("");
  show(
    `<h2>${listTitle(key)}</h2><form id="personalize" data-key="${key}"><div class="pref-options">${labels}</div><button class="primary">${t("doneAction")}</button></form>`,
  );
}
function showScenarios() {
  show(
    `<h2>${copy("Сценарий фокуса", "Focus routine")}</h2><div class="pref-options">${scenarios.map((key) => `<button class="routine" data-action="scenario:${key}" aria-pressed="${state.duration === presets[key]}"><span class="grow">${t(key)} · ${mins(presets[key])}<small>${t(key + "Hint")}</small></span>${icon("tick")}</button>`).join("")}</div><p>${t("webLimits")}</p>`,
  );
}
// A ribbon of offset ellipses echoes the live timer without a second animation loop.
const orbit = `<svg class="orbit" aria-hidden="true" viewBox="0 0 200 200">${Array.from(
  { length: 74 },
  (_, i) => {
    const a = (i / 74) * Math.PI * 2;
    const x = 100 + 57 * Math.cos(a),
      y = 100 + 56 * Math.sin(a);
    return `<ellipse cx="${x}" cy="${y}" rx="${27 + 8 * Math.cos(3 * a)}" ry="${15 + 5 * Math.sin(2 * a)}" transform="rotate(${(i * 360) / 74 + 32 + 36 * Math.sin(3 * a)} ${x} ${y})"/>`;
  },
).join("")}</svg>`;
function settings() {
  const preset = scenarios.find((key) => presets[key] === state.duration);
  const end = [state.endHour % 24, state.endMinute || 0]
    .map((n) => String(n).padStart(2, "0"))
    .join(":");
  const options = Object.keys(preferenceValues)
    .map((key) => {
      const values = state[key];
      const summary =
        values.length === 1
          ? t(values[0])
          : values.length || copy("Нет", "None");
      return `<button data-action="list:${key}" aria-haspopup="dialog">${icon(key === "interests" ? "heart" : "work")}<span class="grow">${listTitle(key)}</span><small>${summary}</small>${icon("arrow")}</button>`;
    })
    .join("");
  return `<div class="preferences">
 <section class="focus-profile">${orbit}
 ${picker("duration", state.timer ? copy("Следующая сессия", "Next session") : copy("Сессия фокуса", "Focus session"), focusTimes, state.duration, mins)}
 ${button("routines", (preset ? t(preset) : copy("Свой режим", "Custom")) + icon("arrow"), "choose-routine")}
 </section>
 <div><h2>${t("profile")}</h2>
 <section class="pref-group">
 <label>${icon("rest")}<span class="grow">${t("desktopDayEnd")}</span><input type="time" required name="dayEnd" value="${end}">${icon("arrow")}</label>
 ${picker("window", copy("Свободное время", "Free time"), windows, state.window, mins)}
 ${options}
 ${state.hidden.length ? button("restore", icon("refresh") + t("resetHidden")) : ""}
 </section></div>
 <div><h2>${copy("Приложение", "App")}</h2>
 <section class="pref-group">
 ${picker("appearance", copy("Стиль", "Style"), ["ios", "classic"], state.appearance, (k) => (k === "ios" ? "iOS" : "Classic"))}
 ${picker("theme", copy("Тема", "Theme"), ["systemMode", "lightMode", "darkMode"], state.theme)}
 ${picker("language", copy("Язык", "Language"), ["auto", "ru", "en"], state.language, (k) => (k === "auto" ? copy("Авто", "Auto") : k === "ru" ? "Русский" : "English"))}
 <label>${icon("dock")}<span class="grow">${copy("Подписи вкладок", "Tab labels")}</span><input type="checkbox" role="switch" name="tabLabels" ${state.tabLabels ? "checked" : ""}></label>
 </section></div>
 <footer>${button("checkUpdate", icon("refresh") + copy("Проверить обновления", "Check for updates"), "quiet")}
 <p id="update" role="status" ${updateAvailable ? "" : "hidden"}>${updateMessage()}</p><p id="version-note" role="status"></p></footer>
 </div>`;
}
async function checkUpdate(control) {
  const status = main.querySelector("#version-note");
  control.disabled = true;
  status.setAttribute("role", "status");
  status.textContent = copy("Проверяем…", "Checking…");
  try {
    if (!navigator.onLine) throw Error();
    const registration = await navigator.serviceWorker.getRegistration();
    await registration.update();
    status.textContent =
      registration.waiting || registration.installing
        ? copy("Найдена новая версия.", "An update is available.")
        : copy("Установлена последняя версия.", "Focuselle is up to date.");
  } catch {
    status.textContent = copy(
      "Не удалось проверить обновления. Проверь подключение.",
      "Couldn’t check for updates. Check your connection.",
    );
  } finally {
    control.disabled = false;
  }
}
function library() {
  return (
    '<section class="catalog"><div class="searchbar"><label>' +
    icon("search") +
    '<input class="grow" type="search" name="search" aria-label="' +
    t("search") +
    '" placeholder="' +
    t("search") +
    '" value="' +
    escapeHTML(query) +
    '">' +
    "</label>" +
    addAction("edit", copy("Создать", "New")) +
    '</div><div class="filters">' +
    picker("filter", "library", ["all", "match", "saved", "mine"], filter) +
    picker("category", "category", ["all", ...categories], category) +
    "</div>" +
    (filter === "match" ? context() : "") +
    '<div id="rows">' +
    rows() +
    "</div></section>"
  );
}
function show(content) {
  dialog.innerHTML =
    '<div class="stack">' +
    content +
    iconButton("cancel", "close", t("cancelItem"), "round close") +
    "</div>";
  const heading = dialog.querySelector("h2");
  const head = document.createElement("div");
  head.className = "choice-head";
  heading.before(head);
  head.append(heading, dialog.querySelector("button.close"));
  heading.id = "dialog-title";
  heading.tabIndex = -1;
  dialog.setAttribute("aria-labelledby", heading.id);
  dialog.showModal();
  dialog.scrollTop = 0;
  heading.focus({ preventScroll: true });
}
function editor(item = {}) {
  show(
    "<h2>" +
      t(item.id ? "editItem" : "create") +
      '</h2><form class="stack" id="editor" data-id="' +
      (item.id || "") +
      `"><div class="group">
      <input required maxlength="160" name="name" aria-label="${t("name")}" placeholder="${t("name")}" value="${escapeHTML(item.name || "")}">
      <input name="detail" aria-label="${t("details")}" placeholder="${t("details")}" value="${escapeHTML(item.detail || "")}">
      </div><div class="group">` +
      picker("category", "category", categories, item.category) +
      picker("minutes", "duration", windows, item.minutes || 15, mins) +
      picker("energy", "energy", [0, 1, 2], item.energy, (i) => t(levels[i])) +
      picker("resource", "resources", resources, item.resource) +
      "</div>" +
      '<button class="primary">' +
      t("saveItem") +
      "</button></form>",
  );
}
function tasks() {
  const ids = [
    "",
    ...state.tasks.filter((task) => !task.done).map((task) => task.id),
  ];
  return (
    '<div class="group">' +
    picker("duration", "duration", focusTimes, state.duration, mins) +
    picker("taskId", "task", ids, state.taskId, (id) =>
      escapeHTML(
        state.tasks.find((item) => item.id === id)?.name || t("noTask"),
      ),
    ) +
    addAction("newTask", t("newItem")) +
    "</div>"
  );
}
function taskForm() {
  show(
    `<h2>${t("newItem")}</h2><form class="stack" id="task"><div class="group"><input name="name" maxlength="160" placeholder="${t("name")}" aria-label="${t("name")}" required></div><button class="primary">${t("addTaskWeb")}</button></form>`,
  );
  dialog.querySelector("#task input").focus();
}
function left() {
  const timer = state.timer;
  return timer.until
    ? Math.min(timer.remaining, Math.max(0, timer.until - Date.now()))
    : timer.remaining;
}
function stop() {
  const timer = state.timer;
  const elapsed = timer.total - left();
  if (elapsed > 0)
    state.history.push({
      item: timer.item,
      start: timer.start,
      elapsed,
      focus: true,
      complete: elapsed === timer.total,
    });
  state.timer = null;
}
function digits(ms) {
  const seconds = Math.max(0, Math.ceil(ms / 1000));
  return [Math.floor(seconds / 60), seconds % 60]
    .map((n) => String(n).padStart(2, "0"))
    .join(":");
}
let lastMinute = Math.floor(Date.now() / minute);
function tick() {
  const currentMinute = Math.floor(Date.now() / minute);
  if (
    currentMinute !== lastMinute &&
    !dialog.open &&
    !choices.open &&
    !document.activeElement?.matches("input,select") &&
    (page === 0 || (page === 1 && !showCatalog))
  ) {
    lastMinute = currentMinute;
    render();
    return;
  }

  if (state.timer && left() === 0) {
    stop();
    save();
    render();
    return;
  }
  document
    .querySelectorAll("#digits,#mini")
    .forEach((el) => (el.textContent = digits(left())));
  const active = document.querySelector("#activityTime");
  if (state.timer) {
    const dial = document.querySelector(".dial canvas");
    if (dial)
      dial.style.setProperty(
        "--remaining",
        (left() / state.timer.total) * 360 + "deg",
      );
  }
  if (active) active.textContent = digits(state.active.end - Date.now());
}
function render(moveFocus = false) {
  locale = ["ru", "en"].includes(state.language)
    ? state.language
    : deviceLanguage;
  document.documentElement.lang = locale;
  const active = document.activeElement;
  const attributes = ["data-action", "data-picker", "name", "value"].filter(
    (name) => active?.hasAttribute(name),
  );
  const scope = nav.contains(active) ? nav : main;
  const restoreFocus = () => {
    if (!moveFocus && !attributes.length) return;
    const replacement =
      !moveFocus &&
      [...scope.querySelectorAll("button, input, select")].find((control) =>
        attributes.every(
          (name) => control.getAttribute(name) === active.getAttribute(name),
        ),
      );
    if (replacement && !replacement.disabled) {
      replacement.focus({ preventScroll: true });
    } else {
      const heading = main.querySelector("h1, h2");
      heading.tabIndex = -1;
      heading.focus({ preventScroll: true });
    }
  };
  document.documentElement.classList.toggle(
    "dark",
    state.theme === "darkMode" ||
      (state.theme === "systemMode" && media.matches),
  );
  document.querySelector('meta[name="theme-color"]').content =
    document.documentElement.classList.contains("dark") ? "#000000" : "#f2f2f7";
  main.dataset.page = pages[page] || "settings";
  document.documentElement.dataset.appearance = state.appearance;
  nav.classList.toggle("labeled", state.tabLabels);
  nav.hidden = false;
  nav.style.setProperty("--tab", page % 4);
  nav.classList.toggle("settings", page === 4);
  nav.innerHTML =
    "<strong>Focuselle</strong>" +
    pages
      .map(
        (key, i) =>
          `<button data-action="go:${i}" ${page === i ? 'aria-current="page"' : ""} aria-label="${t(key)}" title="${t(key)}"><svg viewBox="0 0 24 24" aria-hidden="true">${tabs[i]}</svg><span>${i === 1 ? copy("План", "Plan") : t(key)}</span></button>`,
      )
      .join("");
  const catalogOpen = page === 1 && showCatalog;
  const name = catalogOpen
    ? t(outside ? "desktopHistorySpontaneous" : "library")
    : t(pages[page] || "preferences");
  document.title = name + " · Focuselle";
  const control = catalogOpen
    ? button("back", t("doneAction"))
    : page === 4
      ? iconButton("return", "close", t("doneAction"), "round")
      : iconButton("go:4", "sliders", t("preferences"));
  main.innerHTML =
    (page ? `<header><h1>${name}</h1>${control}</header>` : "") +
    (navigator.onLine || page === 0
      ? ""
      : '<p class="offline">' + t("offline") + "</p>") +
    (state.timer && page !== 0 && page !== 2
      ? button("go:2", t("focusTitle") + ' <span id="mini"></span>', "quiet")
      : "") +
    [todayView, catalogOpen ? library : planner, focus, progress, settings][
      page
    ]();
  main
    .querySelectorAll(".segments button")
    .forEach((el) =>
      el.setAttribute("aria-pressed", el.classList.contains("selected")),
    );
  drawWave();
  restoreFocus();
  tick();
}
function begin(item, p) {
  if (!item || busy()) return;
  const { current, free } = agenda();
  if (p?.time ? current !== p : item.minutes > free) {
    notice(t("desktopTodayActivityFailed"));
    return;
  }
  const start = Date.now();
  state.active = {
    item,
    start,
    end: p?.time
      ? endOf(p)
      : Math.min(endOfDay(today()), start + item.minutes * minute),
    planID: p?.id,
  };
  page = 0;
}
function record(entry, p) {
  if (p) {
    p.done = true;
    p.actual = Math.floor(entry.elapsed / minute);
  }
  state.history.push(entry);
}
function newPlan(item) {
  return { id: crypto.randomUUID(), date: selectedDay, item, time: "" };
}
let draft;
document.addEventListener("click", (event) => {
  if (choices.contains(event.target)) return;
  const pickerButton = event.target.closest("[data-picker]");
  if (pickerButton) return openChoices(pickerButton, event.detail === 0);
  const action = event.target.closest("[data-action]")?.dataset.action;
  if (!action) return;
  const [key, id] = action.split(":");
  const item = all().find((i) => i.id === id);
  const p = state.plans.find((p) => p.id === id);
  const previous = page;
  if (dialog.open) dialog.close();
  switch (key) {
    case "cancel":
      return;
    case "return":
      page = settingsOrigin;
      break;
    case "go":
      if (id === "4" && page !== 4) settingsOrigin = page;
      page = Number(id);
      showCatalog = false;
      outside = false;
      if (page !== 4) selectedDay = today();
      break;
    case "routines":
      return showScenarios();
    case "list":
      return editList(id);
    case "checkUpdate":
      return checkUpdate(event.target.closest("button"));
    case "newTask":
      return taskForm();
    case "newGoal":
    case "goal":
      return goalForm(id);
    case "removeGoal":
    case "remove":
    case "habit":
      if (key !== "habit" || state.habits.some((h) => h.item.id === id)) {
        const target =
          key === "remove"
            ? p.item
            : (key === "habit" ? state.habits : state.goals).find(
                (entry) => entry.item.id === id,
              ).item;
        const label =
          key === "remove"
            ? t("desktopPlannerRemove")
            : key === "habit"
              ? t("desktopHabitRemove")
              : copy("Убрать цель", "Remove goal");
        return show(
          "<h2>" +
            title(target) +
            "</h2><p>" +
            copy(
              "Записи времени останутся в истории.",
              "Time entries will remain in your history.",
            ) +
            "</p>" +
            button("confirm-" + key + ":" + id, label, "destructive"),
        );
      }
      state.habits.push({ item, checks: [] });
      break;
    case "confirm-removeGoal":
      state.goals = state.goals.filter((g) => g.item.id !== id);
      break;
    case "confirm-habit":
      state.habits = state.habits.filter((h) => h.item.id !== id);
      break;
    case "checkHabit": {
      const habit = state.habits.find((h) => h.item.id === id);
      habit.checks = habit.checks.includes(today())
        ? habit.checks.filter((d) => d !== today())
        : [...habit.checks, today()];
      break;
    }
    case "choose":
      return choose();
    case "date":
      selectedDay =
        id === "today"
          ? today()
          : day(
              new Date(selectedDay).setDate(
                new Date(selectedDay).getDate() + Number(id) - 3,
              ),
            );
      break;
    case "outside":
    case "catalog":
      outside = key === "outside";
      showCatalog = true;
      page = 1;
      filter = outside ? "match" : "all";
      query = "";
      category = "all";
      break;
    case "back":
      page = outside ? 0 : 1;
      showCatalog = false;
      outside = false;
      break;
    case "planItem":
      if (p) return planItem(p);
      return;
    case "scheduleNew":
      draft = newPlan(item);
      return schedule(draft);
    case "schedule":
      draft = null;
      return schedule(p);
    case "log":
      return logPlan(p);
    case "confirm-remove":
      state.plans = state.plans.filter((p) => p.id !== id);
      break;
    case "add":
      {
        const existing = onDay(selectedDay).find(
          (p) => p.item.id === id && !p.done && !p.time,
        );
        if (existing) return planItem(existing);
        state.plans.push(newPlan(item));
      }
      break;
    case "start":
      if (p && !p.done && p.date === today()) begin(p.item, p);
      break;
    case "begin":
      begin(item);
      break;
    case "finish": {
      const active = state.active;
      if (!active) return;
      record(
        {
          ...active,
          elapsed: Math.max(0, Math.min(active.end, Date.now()) - active.start),
        },
        state.plans.find((p) => p.id === active.planID),
      );
      state.active = null;
      break;
    }
    case "scenario":
      state.duration = presets[id];
      break;
    case "favorite":
      state.favorites = state.favorites.includes(id)
        ? state.favorites.filter((v) => v !== id)
        : [...state.favorites, id];
      break;
    case "hide":
      state.hidden.push(id);
      break;
    case "restore":
      state.hidden = [];
      break;
    case "detail":
      return detail(item);
    case "edit":
      return editor(item);
    case "confirm":
      return show(
        "<h2>" +
          t("askDelete") +
          "</h2>" +
          button("delete:" + id, t("deleteItem"), "destructive"),
      );
    case "delete":
      state.favorites = state.favorites.filter((v) => v !== id);
      state.hidden = state.hidden.filter((v) => v !== id);
      state.own = state.own.filter((i) => i.id !== id);
      break;
    case "report":
      range = Number(id) || 1;
      kind =
        id === "56" ? "focus" : ["activity", "focus"].includes(id) ? id : "all";
      page = 3;
      break;
    case "range":
      range = Number(id);
      break;
    case "taskFocus":
      if (!state.timer) state.taskId = id;
      page = 2;
      break;
    case "run": {
      if (busy()) return;
      const task = state.tasks.find((i) => i.id === state.taskId);
      const total = state.duration * minute;
      state.timer = {
        item: task ? { ...task } : { id: "focusTitle" },
        total,
        remaining: total,
        until: Date.now() + total,
        start: Date.now(),
      };
      page = 2;
      break;
    }
    case "pause":
      state.timer.remaining = left();
      state.timer.until = state.timer.until
        ? null
        : Date.now() + state.timer.remaining;
      break;
    case "stop":
      stop();
      break;
    default:
      return;
  }
  const move =
    page !== previous ||
    [
      "go",
      "back",
      "catalog",
      "outside",
      "begin",
      "start",
      "finish",
      "run",
      "stop",
    ].includes(key);
  if (
    ![
      "go",
      "return",
      "date",
      "outside",
      "catalog",
      "back",
      "report",
      "range",
    ].includes(key)
  )
    save();
  render(move);
  if (move) window.scrollTo(0, 0);
});
main.addEventListener("input", (event) => {
  if (event.target.name === "search") {
    query = event.target.value;
    document.querySelector("#rows").innerHTML = rows();
  }
});
main.addEventListener("change", (event) => {
  const { name, value, checked } = event.target;
  switch (name) {
    case "filter":
      filter = value;
      break;
    case "category":
      category = value;
      break;
    case "kind":
      kind = value;
      break;
    case "taskDone": {
      const task = state.tasks.find((i) => i.id === value);
      task.done = checked;
      if (checked && state.taskId === value) state.taskId = "";
      break;
    }
    case "dayEnd": {
      if (!value) {
        render();
        return;
      }
      const [hour, minute] = value.split(":").map(Number);
      state.endHour = hour || minute ? hour : 24;
      state.endMinute = minute;
      save();
      return;
    }
    case "appearance":
    case "theme":
    case "language":
      state[name] = value;
      break;
    case "energy":
    case "window":
    case "duration":
      state[name] = Number(value);
      break;
    case "tabLabels":
      state.tabLabels = checked;
      break;
    case "taskId":
      state[name] = value;
      break;
    default:
      return;
  }
  if (!["filter", "category", "kind"].includes(name)) save();
  render();
});
document.addEventListener("submit", (event) => {
  event.preventDefault();
  const form = event.target;
  const data = Object.fromEntries(new FormData(form));
  const p = state.plans.find((p) => p.id === form.dataset.id);
  if (form.id === "personalize") {
    const key = form.dataset.key;
    state[key] = new FormData(form).getAll(key);
    dialog.close();
    save();
    render();
    return;
  }
  if (form.id === "goal") {
    const existing = state.goals.find((g) => g.item.id === data.activity);
    if (existing) existing.target = Number(data.target);
    else
      state.goals.push({
        item:
          data.activity === "focusTitle"
            ? { id: "focusTitle" }
            : all().find((i) => i.id === data.activity),
        target: Number(data.target),
      });
  } else if (form.id === "schedule") {
    const next = {
      ...(p || draft),
      date: day(new Date(data.date + "T12:00")),
      time: data.time,
    };
    if (
      next.time &&
      (endOf(next) > endOfDay(next.date) ||
        onDay(next.date).some(
          (other) =>
            other.id !== next.id &&
            !other.done &&
            other.time &&
            startOf(next) < endOf(other) &&
            endOf(next) > startOf(other),
        ))
    ) {
      const field = form.elements.namedItem("time");
      field.setAttribute("aria-invalid", "true");
      field.setAttribute("aria-describedby", "conflict");
      field.focus();
      form.querySelector('[role="alert"]').textContent = t(
        "desktopPlannerOverlap",
      );
      return;
    }
    if (p) Object.assign(p, next);
    else state.plans.push(next);
    selectedDay = next.date;
    showCatalog = false;
    page = 1;
    draft = null;
  } else if (form.id === "log") {
    if (!p || p.done || state.active?.planID === p.id) return;
    const start =
      p.date === today() ? Date.now() : atTime(p.date, p.time || "12:00");
    record(
      {
        start,
        item: p.item,
        manual: true,
        planID: p.id,
        elapsed: Number(data.minutes) * minute,
      },
      p,
    );
  } else {
    data.name = data.name.trim();
    if (!data.name) {
      const field = form.elements.namedItem("name");
      field.setCustomValidity(copy("Введи название.", "Enter a name."));
      field.reportValidity();
      field.oninput = () => field.setCustomValidity("");
      return;
    }
    data.id = form.dataset.id || crypto.randomUUID();
    if (form.id === "task") {
      form.reset();
      state.tasks.push(data);
      state.taskId = data.id;
    } else {
      data.energy = Number(data.energy);
      data.minutes = Number(data.minutes);
      state.own = [data, ...state.own.filter((i) => i.id !== data.id)];
      // Past records are snapshots. Keep current goal and habit titles up to date.
      for (const row of [...state.goals, ...state.habits]) {
        if (row.item.id === data.id) row.item = data;
      }
      filter = "mine";
      query = "";
      category = "all";
    }
  }
  if (dialog.open) dialog.close();
  save();
  render(true);
});
try {
  const stored = await storage();
  Object.assign(state, stored);
  revision = state.revision || 0;
  const recovered = interruptedSave(stored);
  if (recovered) {
    Object.assign(state, recovered);
    save();
  } else if (stored && !stored.plans && stored.queue?.length) {
    state.plans = stored.queue.map((item) => ({
      ...newPlan(item),
      date: stored.date || today(),
    }));
    delete state.queue;
    save();
  }
  render();
  setInterval(tick, 1000);
  if (changes) changes.onmessage = sync;
  for (const sheet of [choices, dialog]) sheet.addEventListener("close", sync);
  window.addEventListener("pageshow", () => {
    sync();
    tick();
  });
  document.addEventListener("visibilitychange", () => {
    if (!document.hidden) {
      sync();
      tick();
    }
  });
  for (const event of ["online", "offline"])
    window.addEventListener(event, () => {
      if (!choices.open) render();
    });
  media.addEventListener("change", () => render());
  if ("serviceWorker" in navigator) {
    navigator.serviceWorker
      .register("./sw.js", { updateViaCache: "none" })
      .then((registration) => {
        const check = () => {
          updateAvailable = Boolean(
            registration.active && registration.waiting,
          );
          const info = document.querySelector("#update");
          if (info) info.hidden = !updateAvailable;
        };
        check();
        registration.addEventListener("updatefound", () =>
          registration.installing?.addEventListener("statechange", check),
        );
      })
      .catch(() =>
        notice(
          copy(
            "Не удалось включить офлайн-режим. Проверь подключение и перезагрузи страницу.",
            "Offline mode unavailable. Check your connection and reload.",
          ),
        ),
      );
  }
} catch (reason) {
  unavailable();
  console.error(reason);
}
