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
const tabs = [
  '<circle cx="12" cy="12" r="9.5"/><path d="m16 8-2.6 5.4L8 16l2.6-5.4z"/>',
  '<rect x="3" y="5" width="18" height="16" rx="3"/><path d="M8 3V7M16 3V7M4 10H20"/>',
  '<path d="M12 2c1 6-5 7-5 11-1-1-2-2-2-4-5 8 2 13 7 13s9-4 8-10c-.6-4-4-7-8-10Z"/>',
  '<path d="M5 20v-7m7 7V4m7 16V9" stroke-width="2.6"/>',
];
const shapes = {
  back: '<path d="m15 6-6 6 6 6"/>',
  x: '<path d="m6 6 12 12M18 6 6 18"/>',
  sliders: '<path d="M3 5h18M3 12h18M3 19h18M8 3v4m8 3v4m-6 3v4"/>',
  stopSquare: '<rect x="7" y="7" width="10" height="10" rx="1"/>',
  more: '<rect x="4" y="4" width="6" height="6" rx="1.5"/><rect x="14" y="4" width="6" height="6" rx="1.5"/><rect x="4" y="14" width="6" height="6" rx="1.5"/><rect x="14" y="14" width="6" height="6" rx="1.5"/>',
  spark:
    '<path d="M10 3c1 6 2 7 8 8-6 1-7 2-8 9-1-7-2-8-8-9 6-1 7-2 8-8ZM19 2v5m-2.5-2.5h5M19 16v4m-2-2h4"/>',
  rewind: '<path d="M3 4v6h6M3 10a9 9 0 1 1 0 5"/>',
  gear: '<circle cx="12" cy="12" r="3.2"/><path d="M10 2h4l.7 2.4 2 .9 2.2-1.1 2.7 3.4-1.5 2 .3 2.3 1.8 1.5-1.4 4-2.5-.1-1.7 1.5-.4 2.4-4.2.8-1.3-2-2.2-.5-2 1.1-3-3 1-2.3-.9-2.1-2.1-1 .6-4.2 2.5-.4 1.6-1.8-.2-2.1 3.7-1.4Z" transform="translate(1 1) scale(.91)"/>',
  skip: '<path d="m5 5 10 7-10 7zM19 5v14"/>',
  pause: '<path d="M8 5v14M16 5v14" stroke-width="4"/>',
  layers:
    '<path d="m3 7 9-4.5L21 7l-9 4.5zM3 12l9 4.5 9-4.5M3 17l9 4.5 9-4.5" stroke-width="2.2"/>',
  bars: tabs[3],
  flame: tabs[2],
  timer:
    '<path d="M10 3h4M12 9v5l3-2M18 7l2-2"/><circle cx="12" cy="14" r="8"/>',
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
const cycles = [
  [25, 5],
  [50, 10],
  [90, 10],
];
const timerDefaults = {
  rest: 5,
  customCycles: [],
  autoAdvance: true,
  sound: true,
  face: "wave",
  phase: "focus",
};
const minute = 60000;
const mins = (n) => n + " " + t("minute");
const day = (stamp) => new Date(stamp).toDateString();
const today = () => day(Date.now());
const media = matchMedia("(prefers-color-scheme: dark)");
let settingsOrigin = 0;
let page = 0,
  range = 30,
  kind = "all",
  showCatalog = false,
  outside = false,
  catalogOrigin = 1,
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
  tabLabels: true,
  ...timerDefaults,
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
let planImportSelection = 0;
let planImportReceipt = null;
let planImportStatus = "";
function showPlanImportStatus(message = planImportStatus) {
  planImportStatus = message;
  const status = prefs.querySelector("#transfer-status");
  if (status) status.textContent = message;
  const control = prefs.querySelector('[data-action="importPlan"]');
  if (control) control.disabled = Boolean(planImportReceipt);
  const retry = prefs.querySelector('[data-action="retryPlanImport"]');
  if (retry) retry.hidden = !(planImportReceipt && unsaved && !pendingWrites);
}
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
  if (planImportReceipt)
    showPlanImportStatus(copy("План не сохранён. Повтори сохранение.", "Plan not saved. Retry saving."));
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
  if (planImportReceipt) {
    planImportReceipt = null;
    showPlanImportStatus(copy("План не добавлен. Импортируй файл ещё раз.", "Plan not added. Import the file again."));
  }
  state = { ...timerDefaults, ...latest };
  revision = latest.revision || 0;
  unsaved = false;
  if (choices.open) choices.close();
  if (dialog.open) dialog.close();
  render();
}
function sync() {
  if (
    pendingWrites ||
    unsaved ||
    dialog.open ||
    choices.open ||
    prefs.open ||
    !db
  )
    return;
  const request = db.transaction("day").objectStore("day").get("v1");
  request.onsuccess = () => {
    const latest = request.result;
    if (
      !pendingWrites &&
      !unsaved &&
      !dialog.open &&
      !choices.open &&
      !prefs.open &&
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
  const importReceipt = planImportReceipt;
  try {
    const snapshot = structuredClone(state);
    snapshot.writeID = crypto.randomUUID();
    const tx = db.transaction("day", "readwrite");
    const store = tx.objectStore("day");
    const read = store.get("v1");
    pendingIDs.add(snapshot.writeID);
    pendingWrites++;
    document.documentElement.dataset.saving = "true";
    if (importReceipt) showPlanImportStatus(copy("Сохраняем план…", "Saving plan…"));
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
      if (importReceipt && importReceipt === planImportReceipt) {
        planImportReceipt = null;
        const includesRows = (rows, saved) => {
          if (!rows.length) return true;
          const byID = new Map(saved.map((row) => [row.id, row]));
          return rows.every((row) =>
            JSON.stringify(byID.get(row.id)) === JSON.stringify(row)
          );
        };
        const committed = includesRows(importReceipt.plans, snapshot.plans) &&
          includesRows(importReceipt.own, snapshot.own);
        showPlanImportStatus(committed
          ? importReceipt.message
          : copy("План изменён до сохранения. Проверь расписание.", "Plan changed before saving. Check your schedule."));
      }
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
  const symbol = key === "taskId" ? "check" : null;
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
const prefs = document.createElement("dialog");
prefs.id = "preferences";
prefs.setAttribute("aria-labelledby", "prefs-heading");
// Dialog focus restoration can mark a tapped button as keyboard-focused.
document.addEventListener(
  "pointerdown",
  () => document.documentElement.classList.add("using-pointer"),
  true,
);
document.addEventListener(
  "keydown",
  () => document.documentElement.classList.remove("using-pointer"),
  true,
);
function choiceContent(field, option, activities) {
  const name = escapeHTML(option.text);
  if (!activities) return `<span class="grow">${name}</span>`;
  const item = activities.get(option.value);
  const symbol = item?.category || "timer";
  const detail = item
    ? t(item.category) + " · " + mins(item.minutes)
    : copy("Все сессии таймера", "All timer sessions");
  return `<span class="choice-symbol">${icon(symbol)}</span><span class="grow">${name}<small>${detail}</small></span>`;
}

function grip(action) {
  return `<button type="button" class="sheet-grip" data-action="${action}" aria-label="${t("cancelItem")}"></button>`;
}

const sheetAnimations = new WeakMap();
// Read the current preference at gesture time, including WebKit setting changes.
const allowsPressMotion = () => !matchMedia("(prefers-reduced-motion: reduce)").matches;
const compactScroll = matchMedia("(hover: none) and (pointer: coarse), (display-mode: standalone), (display-mode: fullscreen)");
function cancelSheetMotion(sheet) {
  sheetAnimations.get(sheet)?.cancel();
  sheetAnimations.delete(sheet);
}
function animateSheet(sheet, frames, timing, complete) {
  const animation = sheet.animate(frames, { ...timing, fill: "both" });
  sheetAnimations.set(sheet, animation);
  animation.finished.then(() => {
    if (sheetAnimations.get(sheet) !== animation) return;
    sheetAnimations.delete(sheet);
    complete?.();
    animation.cancel();
  }, () => {});
}
function present(sheet) {
  const replacing = sheet.open;
  cancelSheetMotion(sheet);
  sheet.classList.remove("leaving", "dragging");
  sheet.style.removeProperty("--pull");
  if (!replacing) {
    // Desktop browsers may drop a reserved scrollbar gutter while the first sheet opens.
    const first = !dialog.open && !choices.open && !prefs.open;
    const root = document.documentElement;
    if (first) root.style.removeProperty("--modal-gap");
    const width = first && !compactScroll.matches ? document.body.clientWidth : 0;
    sheet.showModal();
    if (width) root.style.setProperty("--modal-gap", Math.max(0, document.body.clientWidth - width) + "px");
  }
  if (allowsPressMotion() && sheet.animate) {
    animateSheet(sheet, [
      { transform: `translateY(${replacing ? 8 : 26}px)`, opacity: replacing ? .93 : .8 },
      { transform: "translateY(0)", opacity: 1 },
    ], { duration: replacing ? 150 : 220, easing: "cubic-bezier(.2,.8,.25,1)" });
  }
}
function dismiss(sheet) {
  if (!sheet.open || sheet.classList.contains("leaving")) return;
  const motion = allowsPressMotion() && sheet.animate;
  const style = motion && getComputedStyle(sheet);
  const from = motion && { transform: style.transform, opacity: style.opacity };
  cancelSheetMotion(sheet);
  sheet.classList.remove("dragging");
  sheet.classList.add("leaving");
  if (!motion) {
    sheet.close();
    return;
  }
  animateSheet(sheet, [from, {
    transform: (from.transform === "none" ? "" : from.transform + " ") + "translateY(24px)",
    opacity: 0,
  }], { duration: 145, easing: "cubic-bezier(.38,0,.65,1)" }, () => sheet.close());
}

for (const sheet of [dialog, choices, prefs]) {
  let drag,
    suppressClick = false;
  sheet.addEventListener("cancel", (e) => {
    e.preventDefault();
    dismiss(sheet);
  });
  sheet.addEventListener(
    "click",
    (e) => {
      if (
        sheet.classList.contains("leaving") ||
        (suppressClick && e.detail) ||
        e.target.closest(".sheet-grip") ||
        (e.target === sheet && outside(e))
      ) {
        e.stopImmediatePropagation();
        e.preventDefault();
        if (!suppressClick || !e.detail) dismiss(sheet);
      }
    },
    true,
  );
  function outside(e) {
    const b = sheet.getBoundingClientRect();
    return (
      e.clientY < b.top ||
      e.clientY > b.bottom ||
      e.clientX < b.left ||
      e.clientX > b.right
    );
  }
  sheet.addEventListener("pointerdown", (e) => {
    suppressClick = false;
    if (
      !e.isPrimary ||
      e.button ||
      outside(e) ||
      e.target.closest("input,textarea,select") ||
      sheet.classList.contains("leaving")
    )
      return;
    const head = e.target.closest(".choice-head");
    if (
      !head &&
      (sheet.scrollTop > 0 ||
        e.target.closest(".choice-list,.pref-options")?.scrollTop > 0)
    )
      return;
    drag = {
      id: e.pointerId,
      y: e.clientY,
      x: e.clientX,
      start: e.timeStamp,
      distance: 0,
    };
  });
  function move(point) {
    const dy = point.clientY - drag.y;
    if (!suppressClick) {
      if (Math.max(Math.abs(dy), Math.abs(point.clientX - drag.x)) < 6) return;
      if (dy < Math.abs(point.clientX - drag.x)) {
        drag = null;
        return;
      }
      suppressClick = true;
      cancelSheetMotion(sheet);
      sheet.classList.add("dragging");
      if (!sheet.hasPointerCapture(drag.id)) sheet.setPointerCapture(drag.id);
    }
    drag.distance = Math.max(0, dy);
    sheet.style.setProperty("--pull", drag.distance + "px");
  }
  // Leave native list scrolling alone until a downward pull at the top.
  sheet.addEventListener(
    "touchmove",
    (e) => {
      if (!drag || e.touches.length !== 1 || !e.cancelable) return;
      move(e.touches[0]);
      if (suppressClick) e.preventDefault();
    },
    { passive: false },
  );
  sheet.addEventListener("pointermove", (e) => {
    if (drag?.id === e.pointerId && e.pointerType !== "touch") move(e);
  });
  function end(e) {
    if (drag?.id !== e.pointerId) return;
    const { distance, start } = drag;
    drag = null;
    sheet.classList.remove("dragging");
    if (
      e.type === "pointerup" &&
      (distance > Math.min(96, sheet.offsetHeight * 0.26) ||
        (distance > 28 && distance / (e.timeStamp - start) > 0.65))
    )
      dismiss(sheet);
    else sheet.style.removeProperty("--pull");
  }
  sheet.addEventListener("pointerup", end);
  sheet.addEventListener("pointercancel", end);
  sheet.addEventListener("close", () => {
    if (sheet.open) return;
    cancelSheetMotion(sheet);
    drag = null;
    suppressClick = false;
  });
}

// The scale moves under a fixed index. A tap selects a tick, a drag
// follows the finger. Persist only the final value of an interaction.
const tickWidth = 9;
function ruler(value, max = 240) {
  return `<div class="minute-scale" role="slider" tabindex="0" aria-label="${t("duration")}" aria-valuenow="${value}" aria-valuetext="${mins(value)}" aria-valuemin="1" aria-valuemax="${max}"><div aria-hidden="true">${Array.from({ length: max }, (_, i) => `<i style="left:${(i + 1) * tickWidth}px">${(i + 1) % 5 === 0 ? i + 1 : ""}</i>`).join("")}</div></div>`;
}
function bindRuler(el, preview, commit) {
  const max = Number(el.getAttribute("aria-valuemax"));
  let value = Number(el.getAttribute("aria-valuenow")),
    drag;
  const set = (n, notify = true) => {
    value = Math.max(1, Math.min(max, n));
    el.setAttribute("aria-valuenow", value);
    el.setAttribute("aria-valuetext", mins(value));
    el.firstElementChild.style.transform =
      "translateX(" + -value * tickWidth + "px)";
    if (notify) preview(value);
  };
  set(value, false);
  el.onkeydown = (e) => {
    const delta = {
      ArrowLeft: -1,
      ArrowRight: 1,
      ArrowUp: 1,
      ArrowDown: -1,
      PageUp: 5,
      PageDown: -5,
      Home: -max,
      End: max,
    }[e.key];
    if (!delta) return;
    e.preventDefault();
    set(value + delta);
    commit(value);
  };
  el.onpointerdown = (e) => {
    if (!e.isPrimary || e.button) return;
    e.stopPropagation();
    el.setPointerCapture(e.pointerId);
    drag = { x: e.clientX, value, id: e.pointerId };
  };
  el.onpointermove = (e) => {
    if (drag?.id !== e.pointerId) return;
    const dx = e.clientX - drag.x;
    if (Math.abs(dx) > 5) drag.moved = true;
    if (drag.moved) set(drag.value - Math.round(dx / tickWidth));
  };
  el.onpointerup = (e) => {
    if (drag?.id !== e.pointerId) return;
    const box = el.getBoundingClientRect();
    if (!drag.moved)
      set(
        value + Math.round((e.clientX - box.left - box.width / 2) / tickWidth),
      );
    drag = null;
    commit(value);
  };
  el.onpointercancel = el.onlostpointercapture = () => {
    if (drag) set(drag.value);
    drag = null;
  };
  return (n) => set(n, false);
}
function timePicker(key, label, value) {
  const name = t(label);
  return `<div class="picker"><span>${name}</span><button type="button" aria-label="${name} · ${mins(value)}" data-picker="${key}" aria-haspopup="dialog"><span>${mins(value)}</span>${icon("arrow")}</button><input type="hidden" name="${key}" value="${value}" aria-label="${name}"></div>`;
}
function editMinutes(trigger, keyboard) {
  const field = trigger.nextElementSibling;
  const max =
    field.name === "duration" ? 240 : field.name === "rest" ? 120 : 480;
  const value = Number(field.value);
  choices.onkeydown = null;
  choices.onclick = null;
  choices.innerHTML = `<div class="choice-head">${grip("closeChoices")}<h2 id="choice-title" tabindex="-1" autofocus>${escapeHTML(field.getAttribute("aria-label"))}</h2></div>
 <form class="custom-time"><label><input id="custom-minutes" aria-label="${t("duration")}" type="number" inputmode="numeric" min="1" max="${max}" required value="${value}">${t("minute")}</label>
 <div class="adjust"><button type="button" class="round" data-action="lessTime">−5</button>${ruler(value, max)}<button type="button" class="round" data-action="moreTime">+5</button></div><button class="primary">${t("doneAction")}</button></form>`;
  const form = choices.querySelector("form"),
    input = form.querySelector("input");
  const sync = bindRuler(
    form.querySelector(".minute-scale"),
    (n) => (input.value = n),
    () => {},
  );
  for (const [key, step] of [
    ["lessTime", -5],
    ["moreTime", 5],
  ]) {
    form.querySelector('[data-action="' + key + '"]').onclick = () => {
      input.value = Math.min(
        max,
        Math.max(1, (input.valueAsNumber || 0) + step),
      );
      sync(input.valueAsNumber);
    };
  }
  input.oninput = () => {
    if (input.validity.valid) sync(input.valueAsNumber);
  };
  input.onfocus = () => input.select();
  form.onsubmit = (e) => {
    e.preventDefault();
    e.stopPropagation();
    if (choices.classList.contains("leaving")) return;
    const n = input.valueAsNumber;
    field.value = n;
    trigger.firstElementChild.textContent = mins(n);
    trigger.setAttribute(
      "aria-label",
      field.getAttribute("aria-label") + " · " + mins(n),
    );
    dismiss(choices);
    field.dispatchEvent(new Event("change", { bubbles: true }));
  };
  choices.onclose = () => {
    if (!choices.open)
      (trigger.isConnected
        ? trigger
        : main.querySelector('[data-picker="' + field.name + '"]')
      )?.focus({ preventScroll: true });
  };
  present(choices);
  if (keyboard) input.focus({ preventScroll: true });
}

function openChoices(trigger, keyboard) {
  const field = trigger.nextElementSibling;
  if (field.type === "hidden") return editMinutes(trigger, keyboard);
  const options = Array.from(field.options);
  const activities =
    ["activity", "manualItem"].includes(field.name)
      ? new Map(all().map((item) => [item.id, item]))
      : null;
  const searchable = options.length > 10;
  choices.innerHTML = `<div class="choice-head">${grip("closeChoices")}<h2 id="choice-title" tabindex="-1" autofocus>${escapeHTML(field.getAttribute("aria-label"))}</h2></div>
 ${searchable ? `<label class="choice-search">${icon("search")}<input type="search" aria-label="${t("search")}" placeholder="${t("search")}" autocomplete="off"></label>` : ""}
 <div class="choice-list"></div>
 <p hidden>${copy("Ничего не найдено. Измени запрос.", "No matches. Try a different search.")}</p>`;
  const list = choices.querySelector(".choice-list");
  const search = choices.querySelector('input[type="search"]');
  function populate() {
    const needle = searchText(search?.value || "");
    list.innerHTML = options
      .filter((o) => searchText(o.text).includes(needle))
      .map(
        (o) =>
          `<button type="button" aria-pressed="${o.selected}" data-index="${o.index}">${choiceContent(field, o, activities)}${o.selected ? icon("tick") : ""}</button>`,
      )
      .join("");
    choices.querySelector("p").hidden = !!list.childElementCount;
    list.scrollTop = 0;
  }
  if (search) search.oninput = populate;
  function select(index) {
    field.selectedIndex = index;
    const value = field.selectedOptions[0].text;
    trigger.firstElementChild.textContent = value;
    trigger.setAttribute(
      "aria-label",
      field.getAttribute("aria-label") + " · " + value,
    );
    dismiss(choices);
    field.dispatchEvent(new Event("change", { bubbles: true }));
  }
  choices.onclick = (event) => {
    const option = event.target.closest("[data-index]");
    if (option) select(Number(option.dataset.index));
  };
  choices.onkeydown = (event) => {
    const steps = { ArrowUp: -1, ArrowDown: 1 };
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
    if (!choices.open && (trigger.isConnected || keyboard))
      (trigger.isConnected
        ? trigger
        : main.querySelector('[data-picker="' + field.name + '"]')
      )?.focus({ preventScroll: true });
  };
  populate();
  present(choices);
  const active = list.querySelector('[aria-pressed="true"]');
  if (keyboard) active?.focus({ preventScroll: true });
  if (active && list.scrollHeight > list.clientHeight) {
    const bottom =
      active.getBoundingClientRect().bottom -
      list.getBoundingClientRect().bottom;
    if (bottom > 0) list.scrollTop = bottom;
  }
}
function context() {
  return (
    '<div class="actions">' +
    picker("energy", "energy", [0, 1, 2], state.energy, (i) => t(levels[i])) +
    timePicker("window", "available", state.window) +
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
    3 *
      Number(
        state.goals.some(
          (g) =>
            g.item.id === item.id &&
            sum(
              state.history
                .filter(
                  (e) => day(e.start) === today() && e.item.id === item.id,
                )
                .map((e) => e.elapsed),
            ) <
              g.target * minute,
        ),
      ) +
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
  const open = onDay(today()).filter((p) => !p.done && p.id !== runningPlan());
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
function overview(trends = false) {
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
    if (e.focus) {
      bucket.focus += e.elapsed;
      if (e.finished) bucket.count++;
    } else {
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
  if (trends)
    return ` <div class="trends">
 <button class="curve" data-action="report:56">
 <small>${icon("clock")}${t("focusTitle")}</small><small>${copy("За 8 недель", "Last 8 weeks")}</small>
 <strong>${timeText(sum(weeks))}</strong>
 ${trendCurve(weeks)}
 </button>
 <button data-action="report:7">
 <small>${icon("target")}${copy("За 7 дней", "Last 7 days")}</small><small>${copy("Минуты по дням", "Minutes per day")}</small>
 <span class="total"><strong>${timeText(weekTotal)}</strong>${change(weekTotal, sum(daily.slice(-14, -7)), copy("К предыдущим 7 дням", "Compared with the previous 7 days"))}</span>
 <span class="bars-week" aria-hidden="true">${week.map((v, i) => `<span><i><b style="height:${(100 * v) / maximum}%"></b></i>${new Date(dates.at(i - 7)).toLocaleDateString(locale, { weekday: "narrow" })}</span>`).join("")}</span>
 </button></div>`;
  return `<div class="dashboard">
 <div class="metrics">
 ${stat("flame", now.count, t("library"), "report:activity", yesterday.count)}
 ${stat("layers", Math.floor(now.focus / minute), copy("Фокус, мин", "Focus, min"), "report:focus", Math.floor(yesterday.focus / minute))}
 ${stat("spark", Math.floor(daily.at(-1) / minute), copy("Всего, мин", "Total, min"), "report:all", Math.floor(daily.at(-2) / minute))}
 </div>
 <div class="month">
 <button data-action="report:30">${copy("Последние 30 дней", "Last 30 days")}<span>${daysActive} / 30 ${icon("arrow")}</span></button>
 <div class="cells">${month.map((v, i) => `<button data-action="detailDay:${i}" aria-label="${dateText(dates[i + 26])} · ${timeText(v.focus + v.activity)}" class="${v.activity + v.focus ? "filled" : v.logged ? "logged" : ""}"></button>`).join("")}</div><output hidden></output></div>
</div>`;
}

// The same activity record can count toward a goal and a habit without
// creating another time entry. Manual habit checks never contribute minutes.
function goals(count = 1) {
  const days = recentDays(count);
  const totals = new Map();
  for (const entry of state.history) {
    if (!days.includes(day(entry.start))) continue;
    if (entry.activity && entry.focus)
      totals.set(
        entry.item.id,
        (totals.get(entry.item.id) || 0) + entry.elapsed,
      );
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
function minutesField(name, label, value, min) {
  return `<div class="minutes-field"><label for="minutes-${name}">${label}</label>
  <div class="stepper">
  <button type="button" data-step="-5" aria-label="${copy("Уменьшить на 5 минут", "Decrease by 5 minutes")}">${icon("minus")}</button>
  <input id="minutes-${name}" name="${name}" type="number" inputmode="numeric" min="${min}" max="1440" value="${value}" required>
  <button type="button" data-step="5" aria-label="${copy("Увеличить на 5 минут", "Increase by 5 minutes")}">${icon("plus")}</button>
  </div></div>`;
}
dialog.addEventListener("click", (event) => {
  const change = event.target.closest("[data-step]");
  if (!change) return;
  const input = change.parentElement.querySelector("input");
  const value = Number(input.value) + Number(change.dataset.step);
  input.value = Math.min(Number(input.max), Math.max(Number(input.min), value));
  input.dispatchEvent(new Event("input", { bubbles: true }));
});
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
 <form id="goal" class="stack"><div class="group">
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
 ${minutesField("target", copy("Минут в день", "Minutes per day"), goal?.target || 30, 1)}</div>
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
          .filter((e) => (!e.focus || e.finished) && e.item.id === item.id)
          .map((e) => day(e.start)),
      );
      const marked = checks.includes(today());
      return `<div class="row"><div class="grow">${title(item)}<div class="dots">${days.map((date) => `<i title="${dateText(date)}" class="${automatic.has(date) || checks.includes(date) ? "filled" : ""}"></i>`).join("")}</div></div>
 <button class="round" data-action="checkHabit:${item.id}" aria-label="${t(marked ? "desktopHabitUndo" : "desktopHabitCheck")} · ${title(item)}" aria-pressed="${marked || automatic.has(today())}" ${automatic.has(today()) ? "disabled" : ""}>${icon("check")}</button>
 ${iconButton("habit:" + item.id, "minus", t("desktopHabitRemove"))}</div>`;
    })
    .join("")}</section>`;
}

// A cross-section of the timer wave, drawn once at display resolution.
const dayWave = `<svg class="day-wave" viewBox="0 0 240 140" aria-hidden="true">${Array.from(
  { length: 38 },
  (_, i) => {
    const f = i / 37;
    return `<path d="M-5 ${66 + 40 * f} C56 ${60 - 90 * f} 74 ${172 - 70 * f} 126 ${83 - 6 * f} S192 ${8 + 144 * f} 254 ${52 + 5 * f}"/>`;
  },
).join("")}</svg>`;

let selection, focusDraft;
const runningPlan = () => state.active?.planID || state.timer?.planID;
const findPlan = (id) => state.plans.find((p) => p.id === id);
const route = (action, label, note, time = icon("arrow")) =>
  button(
    action,
    `<span class="grow">${label}<small>${note}</small></span><span>${time}</span>`,
  );
const morePage = 5;
let moreChild = "", moreFeedback = "";
function moreView() {
  const phase = state.timer?.phase || "focus";
  const timerSummary = state.timer
    ? copy(state.timer.until ? "Идёт" : "На паузе", state.timer.until ? "Running" : "Paused")
    : copy("Таймер для работы и перерывов", "A timer for work and breaks");
  const shortcut = (action, label, caption, glyph, disabled = false) => button(
    action,
    `<span class="more-action-icon">${icon(glyph)}</span><span class="more-action-text"><strong>${label}</strong><small>${caption}</small></span>${icon("arrow")}`,
    "more-action-row", disabled,
  );
  return `<div class="more-page">
  <div class="today-lead"><section class="hero more-hero"><canvas class="living" aria-hidden="true"></canvas>
    <header class="today-heading"><div><h1>${copy("Ещё", "More")}</h1>${navigator.onLine ? "" : `<small>${copy("Без сети", "Offline")}</small>`}</div></header>
    <h2 class="hero-title">${state.timer ? phaseName(phase) : t("focusTitle")}</h2>
    <p class="topline">${timerSummary}</p>
    <div class="chips">
      <div>${icon("timer")}<span>${cycleText()} ${t("minute")}</span></div>
      ${state.timer ? `<div class="more-clock"><span data-more-remaining>${digits(left())}</span></div>` : ""}
    </div>
    ${button("go:2", icon(state.timer ? "arrow" : "timer") + (state.timer ? copy("Вернуться к фокусу", "Return to Focus") : copy("Открыть фокус", "Open Focus")), "primary more-focus")}
    ${state.timer ? button(phase === "focus" ? "startBreak" : "skipBreak", phase === "focus" ? copy("Перейти к перерыву", "Start a break") : copy("Пропустить перерыв", "Skip break"), "more-phase-action") : ""}
  </section></div>
  <div class="today-overview more-overview">
    <section class="more-section more-tools" aria-labelledby="more-tools-title">
      <h2 id="more-tools-title">${copy("План и учёт", "Plan and history")}</h2>
      <div class="more-action-list">
        ${shortcut("addToday", copy("Добавить в план", "Add to plan"), copy("Запланировать занятие на сегодня", "Schedule an activity for today"), "calendar")}
        ${state.active
          ? shortcut("go:0", copy("Текущее занятие", "Current activity"), title(state.active.item), "play")
          : shortcut("suggest", copy("Подобрать занятие", "Find an activity"), busy() ? copy("Доступно после фокуса", "Available after Focus") : copy("Под свободное время и силы", "For the time and energy you have"), "compass", busy())}
      </div>
      ${button("logTime", `<span class="more-action-icon">${icon("clock")}</span><span class="more-action-text"><strong>${copy("Записать время", "Log time")}</strong><small>${copy("Добавить сделанное в историю", "Add finished work to history")}</small></span>${icon("arrow")}`, "more-log-card")}
    </section>
    ${moreFeedback ? `<p class="more-feedback" role="status">${moreFeedback}</p>` : ""}
    <section class="more-utility">
      ${button("go:4", `<span class="more-symbol">${icon("gear")}</span><span class="grow"><b>${t("preferences")}</b><small>${copy("Оформление, распорядок и таймер", "Appearance, routine and timer")}</small></span>${icon("arrow")}`, "more-row")}
    </section>
  </div></div>`;
}
const manualPresets = [15, 30, 60];
function logTime() {
  const items = all();
  if (!items.length) return;
  const activityLabel = copy("Занятие", "Activity");
  const options = items.map((item) => `<option value="${escapeHTML(item.id)}">${title(item)}</option>`).join("");
  show(`<h2>${copy("Записать время", "Log time")}</h2>
  <form class="stack" id="manual">
    <div class="quick-date log-date">${icon("calendar")}<span>${t("todayTitle")} · ${dateText(today())}</span><small>${copy("В историю", "To history")}</small></div>
    <div class="log-activity">
      <span class="log-label">${activityLabel}</span>
      <button type="button" class="log-picker" data-picker="manualItem" aria-haspopup="dialog" aria-label="${activityLabel} · ${title(items[0])}"><span>${title(items[0])}</span>${icon("arrow")}</button>
      <select hidden name="manualItem" aria-label="${activityLabel}">${options}</select>
    </div>
    <fieldset class="log-duration">
      <legend>${t("duration")}</legend>
      <div class="log-minutes">
        <input id="manual-minutes" name="minutes" type="number" inputmode="numeric" min="1" max="1440" step="1" required value="15" aria-label="${t("desktopGoalTimeMinutes")}">
        <label for="manual-minutes">${copy("мин", "min")}</label>
      </div>
      <div class="log-presets" role="group" aria-label="${copy("Быстрый выбор длительности", "Quick duration presets")}">
        ${manualPresets.map((n) => `<button type="button" data-log-preset="${n}" aria-pressed="${n === 15}">${mins(n)}</button>`).join("")}
      </div>
    </fieldset>
    <p class="log-hint">${copy("Запись не меняет план и не запускает таймер.", "This won’t change your plan or start the timer.")}</p>
    <button class="primary" type="submit">${copy("Сохранить в историю", "Save to history")}</button>
  </form>`, "log-time");
  const form = dialog.querySelector("#manual");
  const minutes = form.elements.minutes;
  const update = () => {
    for (const preset of form.querySelectorAll("[data-log-preset]"))
      preset.setAttribute("aria-pressed", String(Number(preset.dataset.logPreset) === minutes.valueAsNumber));
  };
  form.addEventListener("input", update);
  form.addEventListener("click", (event) => {
    const preset = event.target.closest("[data-log-preset]");
    if (!preset) return;
    minutes.value = preset.dataset.logPreset;
    update();
  });
}
function suggestions() {
  const ranked = candidates();
  const unique = ranked.filter(
    (i, index) => ranked.findIndex((j) => j.category === i.category) === index,
  );
  const list = [...unique, ...ranked.filter((i) => !unique.includes(i))].slice(
    0,
    4,
  );
  show(`<h2>${copy("Подбор занятий", "Activity suggestions")}</h2><p class="sheet-context">${available() ? mins(available()) + " · " + t(levels[state.energy]) : t("noTime")}</p>
 <div class="routes suggestion-rows">${list.map((item) => route("begin:" + item.id, title(item), t(item.category), mins(item.minutes))).join("")}
 ${!list.length && available() ? `<p>${copy("Попробуй изменить время или уровень сил.", "Try a different duration or energy level.")}</p>` : ""}
 ${route("outside", copy("Другие варианты", "More suggestions"), copy("Время, силы и категории", "Time, energy and categories"))}
 ${route("go:1", t("desktopPlanner"), copy("Выбрать другое время", "Choose another time"))}</div>`);
}
function modes(item, p) {
  if (!item || busy()) return;
  const ref = p ? "plan:" + p.id : "item:" + item.id;
  const options = [
    [
      "watch",
      copy("Секундомер", "Stopwatch"),
      copy("Считать время с нуля", "Count up from zero"),
      "clock",
    ],
    ["pom", t("focusTitle"), cycleText(), "timer"],
    [
      "done",
      copy("Уже сделано", "Already done"),
      copy("Отметить без таймера", "Mark complete without a timer"),
      "check",
    ],
  ];
  const preferred = state.modes?.[item.id];
  options.sort(
    (a, b) => Number(b[0] === preferred) - Number(a[0] === preferred),
  );
  show(
    `<h2>${title(item)}</h2><p>${t(item.category)} · ${mins(item.minutes)}</p><div class="routes">${options.map(([key, label, note, symbol]) => route(key + ":" + ref, label, note, icon(symbol))).join("")}</div>`,
  );
}
function elapsedActive() {
  const a = state.active;
  return Math.max(
    0,
    (a.watch ? a.pausedAt || Date.now() : Math.min(Date.now(), a.end)) -
      a.start -
      (a.pauses || 0),
  );
}
function todayView() {
  const { choice, open, upcoming, free, current } = agenda();
  const selected = selection?.date === today() ? selection.id : null;
  const planned =
    selected === "focus"
      ? null
      : open.find(
          (p) =>
            p.id === selected &&
            (p === current || (!p.time && p.item.minutes <= free)),
        ) || choice;

  const item = state.active?.item ||
    state.timer?.item ||
    planned?.item || { id: "focusTitle" };
  const duration = planned
    ? planned.time
      ? Math.ceil((endOf(planned) - Date.now()) / minute)
      : planned.item.minutes
    : state.duration;
  const discover = !busy() && !planned && selected !== "focus";
  const action = discover
    ? free
      ? "suggest"
      : "tomorrow"
    : planned
      ? "start:" + planned.id
      : "run";
  const note = state.active?.pausedAt
    ? copy("На паузе", "Paused")
    : discover
      ? free
        ? upcoming
          ? upcoming.time + " · " + title(upcoming.item)
          : copy(
              "По времени, силам и интересам",
              "Based on time, energy and interests",
            )
        : copy("Можно составить план на завтра", "Plan ahead for tomorrow")
      : state.active
        ? t("activityRunning")
        : state.timer
          ? state.timer.until
            ? state.timer.phase && state.timer.phase !== "focus"
              ? copy("Далее", "Next") +
                " · " +
                t("focusTitle") +
                " " +
                mins(state.duration)
              : t("focusTimeLabel")
            : copy("На паузе", "Paused")
          : planned
            ? [t("planNext"), t(item.category)].join(" · ")
            : upcoming
              ? upcoming.time + " · " + title(upcoming.item)
              : copy("Затем перерыв", "Then a break") +
                " · " +
                mins(state.rest);
  const length = planned
    ? `<span>${icon("clock")}${mins(duration)}</span>`
    : icon("clock") + timePicker("duration", "duration", state.duration);

  const chips = discover
    ? `<div class="chips"><div>${icon("clock")}${timePicker("window", "available", free ? available() : state.window)}</div><div>${icon("spark")}${picker("energy", "energy", [0, 1, 2], state.energy, (i) => t(levels[i]))}</div></div>`
    : `<div class="chips"><div>${length}</div>
  <span>${icon("target")}${open.length ? copy("В плане", "Planned") + " · " + open.length : copy("Нет планов", "No plans")}</span></div>`;
  const date = new Date().toLocaleDateString(locale, {
    weekday: "long",
    day: "numeric",
    month: "long",
  });
  const label = discover
    ? copy("Свободное время", "Free time")
    : state.active || (!state.timer && planned)
      ? t("library")
      : copy("Фокус-сессия", "Focus session");
  const tag = busy()
    ? copy("Сейчас", "Now")
    : planned
      ? copy("В плане", "Planned")
      : cycleText();
  return `<div class="split today-layout"><div class="today-lead"><section class="hero"><canvas class="living" aria-hidden="true"></canvas>
 <header class="today-heading"><div><h1>${t("todayTitle")}</h1><small>${navigator.onLine ? date : copy("Без сети", "Offline")}</small></div></header>
 <h2 class="hero-title">${busy() ? (state.timer?.phase && state.timer.phase !== "focus" ? phaseName(state.timer.phase) : title(item)) : button("choose", `<span>${discover ? (free ? copy("Окно фокуса", "Focus window") : copy("День завершён", "Day complete")) : item.id === "focusTitle" ? copy("Глубокий фокус", "Deep focus") : title(item)}</span>${icon("arrow")}`, "hero-options")}</h2>
 <div class="topline hero-context"><p>${note || label}</p>${!busy() && planned && free ? iconButton("suggest", "compass", copy("Подобрать занятие", "Find an activity"), "round context-action") : discover ? `<span class="tag">${copy("До ", "Until ")}${upcoming && startOf(upcoming) < endOfDay(today()) ? upcoming.time : new Date(endOfDay(today())).toLocaleTimeString(locale, { hour: "2-digit", minute: "2-digit", hourCycle: "h23" })}</span>` : !busy() && !planned ? button("routines", tag, "tag") : `<span class="tag">${tag}</span>`}</div>
 ${busy() ? `<div class="timer" id="${state.timer ? "digits" : "activityTime"}"></div>` : chips}
 ${state.active ? `<div class="activity-controls">${state.active.watch ? iconButton("pauseWatch", state.active.pausedAt ? "play" : "pause", state.active.pausedAt ? copy("Продолжить", "Resume") : t("pauseItem")) : ""}${button("finish", t("finish"), "primary")}</div>` : state.timer ? button("go:2", copy("Открыть таймер", "Open timer"), "primary") : button(action, discover ? (free ? icon("compass") + copy("Подобрать занятие", "Find an activity") : t("desktopPlanner")) : icon("play") + (planned ? t("startItem") : t("focusNow")), "primary")}
 </section></div>
 <div class="today-overview">${overview()}${overview(true)}</div>
 <div class="today-plan">${planList(today(), true)}${goals()}${habits()}</div></div>`;
}
function planList(date, home = false) {
  const plans = onDay(date);
  const { current, free } = agenda();
  const rows = plans
    .map((p) => {
      const running = p.id === runningPlan();
      const canStart =
        !busy() &&
        !p.done &&
        date === today() &&
        (p.time ? current === p : p.item.minutes <= free);
      const duration = mins(p.done ? p.actual : p.item.minutes);
      const status = running
        ? t("activityRunning")
        : p.done
          ? t("doneAction")
          : p.time && endOf(p) <= Date.now()
            ? t("dayMissed")
            : t(p.item.category);
      const time = p.time || t("desktopPlannerNoTime");
      return `<div class="plan-line ${running || current === p ? "current" : ""}">
 <button data-action="planItem:${p.id}" class="entry">${home ? (p.done ? icon("check") : "<i></i>") : ""}<span class="grow">${home ? "" : `<small>${time} · ${duration}</small>`}<strong>${title(p.item)}</strong><small>${status}${home ? " · " + time : ""}</small></span></button>
 ${button(canStart ? "start:" + p.id : "planItem:" + p.id, (home ? duration : "") + icon(canStart ? "play" : p.done && !home ? "check" : "arrow"), "entry-action").replace("<button", `<button aria-label="${canStart ? t("startItem") : t("desktopPlanner")} · ${title(p.item)}"`)}
 </div>`;
    })
    .join("");
  if (home)
    return `<section class="queue home-queue"><div class="row"><h2 class="grow">${copy("Расписание на сегодня", "Today's schedule")}</h2>${button("go:1", copy("Весь план", "Full plan") + icon("arrow"), "quiet")}</div>${rows || button("planToday", icon("plus") + t("desktopPlannerAdd"), "empty-plan")}</section>`;
  return `<section class="queue">${rows ? `<div class="timeline">${rows}</div>` : `<div class="plan-empty"><small>${dateText(date)}</small><h2>${copy("Свободный день", "An open day")}</h2><p>${copy("На этот день ничего не запланировано.", "Nothing is planned for this day.")}</p>${button("quickAdd", icon("plus") + t("desktopPlannerAdd"), "primary")}</div>`}${button("outside", `<span class="plan-outside-icon">${icon("compass")}</span><span class="grow"><strong>${t("desktopHistorySpontaneous")}</strong><small>${copy("Выбрать занятие без расписания", "Choose an activity without scheduling it")}</small></span>${icon("arrow")}`, "plan-outside", busy())}</section>`;
}
function weekNumber(date) {
  const d = new Date(date);
  d.setDate(d.getDate() + 4 - (d.getDay() || 7));
  return Math.ceil(
    ((Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()) -
      Date.UTC(d.getFullYear(), 0, 1)) /
      86400000 +
      1) /
      7,
  );
}
function planner() {
  const around = new Date(selectedDay);
  const dates = Array.from({ length: 7 }, (_, i) =>
    day(new Date(around).setDate(around.getDate() + i - 3)),
  );
  const scheduled = onDay(selectedDay);
  const planned = sum(scheduled.map((p) => p.item.minutes));
  const remaining = sum(
    scheduled.filter((p) => !p.done).map((p) => p.item.minutes),
  );
  const free = Math.max(0, state.window - remaining);
  const days = dates.map((d, i) => {
    const date = new Date(d);
    const isToday = d === today();
    const isSelected = d === selectedDay;
    const hasPlan = onDay(d).length > 0;
    const label = [
      isToday ? t("todayTitle") : "",
      date.toLocaleDateString(locale, { weekday: "long", day: "numeric", month: "long" }),
      hasPlan ? copy("есть план", "activities planned") : "",
    ].filter(Boolean).join(" · ");
    return `<button type="button" class="${isSelected ? "primary" : ""}" data-action="date:${i}" aria-label="${escapeHTML(label)}" aria-pressed="${isSelected}" ${isToday ? 'aria-current="date"' : ""} data-has-plan="${hasPlan}">
      <small>${date.toLocaleDateString(locale, { weekday: "short" }).replace(".", "")}</small>
      <span class="weekstrip-date" aria-hidden="true">${date.getDate()}</span>
    </button>`;
  }).join("");
  return `<section class="calendar-card"><div class="weekstrip" role="group" aria-label="${copy("Дни недели", "Days of the week")}">${days}</div>
 <div class="calendar-summary"><div><small>${copy("Запланировано на день", "Planned today")}</small><strong>${timeText(planned * minute)}</strong></div><div><small>${copy("Свободно", "Free")}</small><b>${timeText(free * minute)}</b></div></div></section>
 ${selectedDay !== today() ? button("date:today", t("todayTitle"), "quiet") : ""}
 ${planList(selectedDay)}`;
}
function choose() {
  const { current, free, open } = agenda();
  const row = (action, label, note, time = "") =>
    button(
      action,
      `<span class="grow">${label}<small>${note}</small></span><span>${time}</span>`,
    );
  const eligible = open.filter(
    (p) => p === current || (!p.time && p.item.minutes <= free),
  );
  show(`<h2>${t("desktopCatalogChoose")}</h2><p>${copy("Для запуска на главном экране", "Choose what to start on Today")}</p><div class="routes">
  ${route("suggest", copy("Подобрать занятие", "Find an activity"), mins(available()))}
  ${eligible.map((p) => row("selectPlan:" + p.id, title(p.item), t(p.item.category), mins(p.item.minutes))).join("")}
  ${row("selectPlan:focus", copy("Глубокий фокус", "Deep focus"), copy("Фокус-сессия", "Focus session"), mins(state.duration))}
  ${row("outside", t("desktopHistorySpontaneous"), copy("Начать без добавления в план", "Start without changing your plan"), icon("arrow"))}
  ${row("go:1", t("desktopPlanner"), copy("Выбрать занятие и время", "Choose an activity and time"), icon("arrow"))}
  </div>`);
}
const quickPresets = [25, 45, 60];
let quickAddDraft, quickCatalogDraft;
function quickAdd(entry = { origin: page, date: selectedDay, name: "", duration: 45 }) {
  quickAddDraft = entry;
  const isToday = entry.date === today();
  show(`<h2>${copy("Новое занятие", "New activity")}</h2>
  <form class="stack" id="quick-add">
    <div class="quick-date">${icon("calendar")}<span>${isToday ? copy("Сегодня", "Today") + " · " : ""}${dateText(entry.date)}</span><small>${t("desktopPlannerNoTime")}</small></div>
    <label class="quick-name"><span>${t("name")}</span><input name="name" required maxlength="160" autocomplete="off" placeholder="${copy("Например, почитать", "For example, read a book")}" value="${escapeHTML(entry.name)}"></label>
    <fieldset class="quick-duration"><legend>${t("duration")}</legend>
      <div class="work-lengths">${quickPresets.map((n) => `<label><input type="radio" name="quickPreset" value="${n}" ${n === entry.duration ? "checked" : ""}><span>${mins(n)}</span></label>`).join("")}</div>
      <div class="quick-custom"><button type="button" class="quiet" data-picker="quickDuration" aria-haspopup="dialog" aria-label="${copy("Другая длительность", "Custom duration")} · ${mins(entry.duration)}"><span>${quickPresets.includes(entry.duration) ? copy("Другая длительность", "Custom duration") : mins(entry.duration) + " · " + copy("Изменить", "Edit")}</span>${icon("arrow")}</button><input type="hidden" name="quickDuration" value="${entry.duration}" aria-label="${copy("Длительность занятия", "Activity duration")}"></div>
    </fieldset>
    <button type="submit" class="primary">${copy("Добавить в план", "Add to plan")}</button>
    ${button("catalog", `${icon("book")}<span>${copy("Выбрать готовое занятие", "Choose an existing activity")}</span>${icon("arrow")}`, "quick-catalog")}
  </form>`, "quick-add");
  dialog.querySelector("#quick-add [name=name]")?.focus({ preventScroll: true });
}
function syncQuickDuration(form, duration) {
  form.elements.quickDuration.value = duration;
  for (const radio of form.querySelectorAll("[name=quickPreset]"))
    radio.checked = Number(radio.value) === duration;
  const button = form.querySelector('[data-picker="quickDuration"]');
  button.firstElementChild.textContent = quickPresets.includes(duration)
    ? copy("Другая длительность", "Custom duration") : mins(duration) + " · " + copy("Изменить", "Edit");
  button.setAttribute("aria-label", copy("Другая длительность", "Custom duration") + " · " + mins(duration));
}
function planItem(p) {
  const running = runningPlan() === p.id;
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
            (p.time && startOf(p) > Date.now()
              ? button(
                  "remind:" + p.id,
                  icon("calendar") +
                    copy(
                      "В календарь · за 5 минут",
                      "Calendar · 5 min reminder",
                    ),
                )
              : "") +
            button("remove:" + p.id, t("desktopPlannerRemove"))),
  );
}
function dateKey(date) {
  const d = new Date(date);
  return [d.getFullYear(), d.getMonth() + 1, d.getDate()]
    .map((n) => String(n).padStart(2, "0"))
    .join("-");
}
const clashes = (plan, plans) =>
  plan.time &&
  (endOf(plan) > endOfDay(plan.date) ||
    plans.some(
      (other) =>
        other.date === plan.date &&
        other.id !== plan.id &&
        !other.done &&
        other.time &&
        startOf(plan) < endOf(other) &&
        endOf(plan) > startOf(other),
    ));
function download(name, type, content) {
  const link = document.createElement("a");
  link.href = URL.createObjectURL(new Blob([content], { type }));
  link.download = name;
  link.click();
  setTimeout(() => URL.revokeObjectURL(link.href), 60000);
}
function exportPlan() {
  const plans = state.plans
    .filter((p) => !p.done && dateKey(p.date) >= dateKey(today()))
    .map(({ id, item, date, time }) => ({
      id,
      item,
      day: dateKey(date),
      startMinute: time
        ? Number(time.slice(0, 2)) * 60 + Number(time.slice(3))
        : null,
    }));
  const json = JSON.stringify({ format: "focuselle-plan-1", plans });
  if (plans.length > 2000 || new Blob([json]).size > 4194304)
    return notice(t("planFileError"));
  download("Focuselle-plan.json", "application/json", json);
}
async function importPlan(file) {
  if (!file || planImportReceipt) return;
  const selection = ++planImportSelection;
  showPlanImportStatus("");
  try {
    if (file.size > 4194304) throw Error();
    const data = JSON.parse(await file.text());
    if (selection !== planImportSelection) return;
    if (
      data.format !== "focuselle-plan-1" ||
      !Array.isArray(data.plans) ||
      data.plans.length > 2000
    )
      throw Error();
    const plans = [...state.plans],
      own = [...state.own];
    const validID = (value) =>
      typeof value === "string" && /^[a-zA-Z0-9_-]{1,128}$/.test(value);
    for (const {
      id,
      item,
      day: date,
      startMinute: n,
      completedAt,
    } of data.plans) {
      const local = day(new Date(date + "T12:00"));
      if (
        !validID(id) ||
        !validID(item.id) ||
        !categories.includes(item.category) ||
        !resources.includes(item.resource) ||
        !Number.isInteger(item.minutes) ||
        item.minutes < 1 ||
        item.minutes > 1440 ||
        ![0, 1, 2].includes(item.energy) ||
        (item.detail != null && typeof item.detail !== "string") ||
        (item.name != null && typeof item.name !== "string") ||
        (!item.name && !catalog.items.some((i) => i.id === item.id)) ||
        dateKey(local) !== date ||
        (n != null && (!Number.isInteger(n) || n < 0 || n >= 1440))
      )
        throw Error();
      if (
        completedAt != null ||
        date < dateKey(today()) ||
        plans.some((p) => p.id === id)
      )
        continue;
      const time =
        n == null
          ? ""
          : [Math.floor(n / 60), n % 60]
              .map((v) => String(v).padStart(2, "0"))
              .join(":");
      const clean = {
        id: item.id,
        name: item.name,
        detail: item.detail,
        category: item.category,
        energy: item.energy,
        resource: item.resource,
        minutes: item.minutes,
      };
      const plan = { id, item: clean, date: local, time };
      if (clashes(plan, plans)) continue;
      plans.push(plan);
      if (
        item.name &&
        ![...own, ...catalog.items].some((i) => i.id === item.id)
      )
        own.push(clean);
    }
    const count = plans.length - state.plans.length;
    const message =
      t("planTransferred") +
      " · " +
      count +
      ". " +
      t("planSkipped") +
      " · " +
      (data.plans.length - count);
    if (!count) {
      showPlanImportStatus(message);
      return;
    }
    planImportReceipt = {
      message,
      plans: structuredClone(plans.slice(state.plans.length)),
      own: structuredClone(own.slice(state.own.length)),
    };
    state.plans = plans;
    state.own = own;
    showPlanImportStatus(copy("Сохраняем план…", "Saving plan…"));
    save();
  } catch {
    if (selection === planImportSelection) showPlanImportStatus(t("planFileError"));
  }
}
function calendarEvent(p) {
  const stamp = (ms) =>
    new Date(ms).toISOString().replaceAll(/[-:]/g, "").split(".")[0] + "Z";
  const name = (p.item.name || t(p.item.id))
    .replaceAll("\\", "\\\\")
    .replace(/[\r\n]+/g, " ")
    .replace(/[,;]/g, "\\$&");
  const lines = [
    "BEGIN:VCALENDAR",
    "VERSION:2.0",
    "PRODID:-//Focuselle//Planner//EN",
    "BEGIN:VEVENT",
    "UID:" + p.id + "@focuselle",
    "DTSTAMP:" + stamp(Date.now()),
    "DTSTART:" + stamp(startOf(p)),
    "DTEND:" + stamp(endOf(p)),
    "SUMMARY:" + name,
    "BEGIN:VALARM",
    "TRIGGER:-PT5M",
    "ACTION:DISPLAY",
    "DESCRIPTION:" + name,
    "END:VALARM",
    "END:VEVENT",
    "END:VCALENDAR",
    "",
  ];
  download("Focuselle.ics", "text/calendar;charset=utf-8", lines.join("\r\n"));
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
 <label class="pref-toggle"><span>${copy("Повторять еженедельно", "Repeat weekly")}<small>${copy("Создать ещё 4 занятия", "Create 4 more activities")}</small></span><input type="checkbox" name="repeat" role="switch"></label>
 <p role="alert" id="conflict"></p><button class="primary">${t("saveItem")}</button></form>`);
}
function logPlan(p) {
  show(`<h2>${title(p.item)}</h2><form id="log" class="stack" data-id="${p.id}"><p>${t("desktopMVPLogDetail")}</p>
 <div class="group">${minutesField("minutes", t("desktopGoalTimeMinutes"), p.item.minutes, 0)}</div>
 <button class="primary">${t("saveItem")}</button></form>`);
}

function searchText(value) {
  return value.trim().toLowerCase().replaceAll("ё", "е");
}
let catalogConditionsOpen = false;
function rows() {
  const plans = onDay(selectedDay);
  const { free } = agenda();
  const needle = searchText(query);
  const items = (filter === "match" ? candidates() : all()).filter(
    (i) =>
      (category === "all" || i.category === category) &&
      (filter !== "saved" || state.favorites.includes(i.id)) &&
      (filter !== "mine" || i.name) &&
      searchText(i.name || t(i.id)).includes(needle),
  );
  const canRun = (item) => !busy() && item.minutes <= free;
  const row = (item) => {
    const added = plans.find((p) => p.item.id === item.id && !p.done);
    const action = outside ? "begin:" + item.id : added ? "planItem:" + added.id : "add:" + item.id;
    const glyph = outside ? "play" : added ? "check" : "plus";
    const label = outside ? t("startItem") : added ? t("desktopCatalogAdded") : t("desktopPlannerAdd");
    return `<div class="row catalog-inline-row">
      ${button("detail:" + item.id, `<span class="catalog-row-glyph" aria-hidden="true">${icon(item.category)}</span><span class="catalog-inline-text"><strong>${title(item)}</strong><small>${mins(item.minutes)} · ${t(item.category)}</small></span>`, "quiet")}
      <button type="button" class="catalog-action" data-action="${action}" aria-label="${label} · ${title(item)}" ${outside && !canRun(item) ? "disabled" : ""}>${icon(glyph)}</button>
    </div>`;
  };
  if (!items.length)
    return `<section class="catalog-empty"><h2>${copy("Нет совпадений", "No matches")}</h2><p>${copy("Попробуй другой запрос или условия.", "Try a different search or filters.")}</p>
      ${query || category !== "all" || filter !== "all" ? button("clearSearch", copy("Сбросить поиск и фильтры", "Clear search and filters"), "clear-search") : ""}
    </section>`;
  const browse = outside && !needle && category === "all";
  const feature = browse && filter === "match" && canRun(items[0]) ? items[0] : null;
  const others = feature ? items.slice(1) : items;
  const quick = others.filter((item) => item.minutes <= 15);
  const longer = others.filter((item) => item.minutes > 15);
  const sections = feature && quick.length && longer.length
    ? [[copy("До 15 минут", "15 minutes or less"), quick], [copy("Больше времени", "More time"), longer]]
    : [[copy(feature ? "Ещё занятия" : "Занятия", feature ? "More activities" : "Activities"), others]];
  return `${feature ? `<section class="catalog-feature">
    <small>${copy("Подходит сейчас", "A fit for now")}</small>
    <h2>${button("detail:" + feature.id, "<span>" + title(feature) + "</span>" + icon("arrow"), "catalog-feature-title")}</h2>
    <div class="catalog-meta"><span>${icon("clock")}${mins(feature.minutes)}</span><span>${icon(feature.category)}${t(feature.category)}</span></div>
    ${button("begin:" + feature.id, icon("play") + t("startItem"), "primary")}
  </section>` : ""}
  ${sections.filter(([, items]) => items.length).map(([label, items]) => `<div class="catalog-body">
    <div class="catalog-results-heading"><h2>${category !== "all" ? t(category) : label}</h2><small>${items.length}</small></div>
    <div class="catalog-results catalog-inline-results">${items.map(row).join("")}</div>
  </div>`).join("")}`;
}
function catalogActivitySheet(item, saved) {
  const cannotStart = busy() || item.minutes > agenda().free;
  const habit = state.habits.some((h) => h.item.id === item.id);
  const action = (id, label, glyph, end = "arrow", disabled = false) =>
    button(id + ":" + item.id, `${icon(glyph)}<span>${label}</span>${icon(end)}`, "catalog-detail-action", disabled);
  show(`<h2>${title(item)}</h2>
  <div class="catalog-meta">
    <span>${icon("clock")}${mins(item.minutes)}</span>
    <span>${icon(item.category)}${t(item.category)}</span>
    <span>${icon("layers")}${t(levels[item.energy])}</span>
    ${item.resource && item.resource !== "none" ? `<span>${t(item.resource)}</span>` : ""}
  </div>
  ${item.detail ? `<p class="catalog-detail-description">${escapeHTML(item.detail)}</p>` : ""}
  ${outside
    ? button("begin:" + item.id, icon("play") + t("startItem"), "primary catalog-detail-primary", cannotStart)
    : button("add:" + item.id, icon("plus") + t("desktopCatalogAdd"), "primary catalog-detail-primary")}
  <div class="catalog-detail-actions" role="group" aria-label="${copy("Действия с занятием", "Activity actions")}">
    ${outside ? "" : action("scheduleNew", t("desktopCatalogSchedule"), "calendar") + action("begin", t("desktopHistorySpontaneous"), "play", "arrow", cannotStart)}
    ${action("goal", t("progressGoals"), "target")}
    ${action("habit", t(habit ? "desktopHabitRemove" : "desktopHabitAdd"), "refresh")}
    ${action("favorite", t("saved"), "heart", saved ? "tick" : "arrow")}
    ${action("hide", copy("Скрыть из подбора", "Hide from suggestions"), "minus", "arrow", state.hidden.includes(item.id))}
  </div>
  ${item.name ? `<div class="catalog-detail-actions">
    ${action("edit", t("editItem"), "art")}
    ${action("confirm", t("deleteItem"), "x")}
  </div>` : ""}`, "catalog-activity");
}
function detail(item) {
  const saved = state.favorites.includes(item.id);
  if (page === 1 && showCatalog) return catalogActivitySheet(item, saved);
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
// Arena's horizontal contours, sized for the hero and the rhythm sheet.
let livingFrame;
function drawLiving() {
  cancelAnimationFrame(livingFrame);
  const canvas = main.querySelector(
    prefs.open ? "#preferences .living" : ".hero .living",
  );
  if (!canvas) return;
  const ctx = canvas.getContext("2d"),
    color = getComputedStyle(canvas).color;
  const count = prefs.open ? 4 : 5,
    intensity = prefs.open ? 0.8 : 0.6,
    speed = prefs.open ? 1.2 : 0.8;
  let previous = -Infinity;
  function paint(ms) {
    if (!reduceMotion.matches) livingFrame = requestAnimationFrame(paint);
    if (ms - previous < 32) return;
    previous = ms;
    const { width: w, height: h } = canvas.getBoundingClientRect();
    const dpr = Math.min(3, devicePixelRatio || 1);
    if (!w || !h) return;
    if (
      canvas.width !== Math.round(w * dpr) ||
      canvas.height !== Math.round(h * dpr)
    ) {
      canvas.width = Math.round(w * dpr);
      canvas.height = Math.round(h * dpr);
    }
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, w, h);
    const time = reduceMotion.matches ? 0 : ms * 0.00072 * speed;
    for (let i = 0; i < count; i++) {
      ctx.beginPath();
      ctx.lineWidth = 1.25;
      ctx.strokeStyle = color;
      ctx.globalAlpha = 0.15 + (1 - i / (count - 1)) * 0.35;
      const offset = h * 0.5 + Math.sin(time * 0.8 + i * 0.5) * 14 * intensity;
      for (let x = 0; x <= w + 4; x += 4) {
        const u = x / w,
          a = Math.sin(u * Math.PI) * intensity;
        const y =
          offset +
          Math.sin(u * 5.2 + time * 1.2 + i * 0.4) * 20 * a +
          Math.cos(u * 10.4 - time * 0.9 + i * 0.7) * 10 * a;
        ctx.lineTo(x, y);
      }
      ctx.stroke();
    }
  }
  paint(performance.now());
}
reduceMotion.addEventListener("change", drawLiving);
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
  ctx.strokeStyle = getComputedStyle(canvas).color;
  let previous;
  function paint(time) {
    if (previous !== undefined && time - previous < 32) {
      waveFrame = requestAnimationFrame(paint);
      return;
    }
    if (previous !== undefined) wavePhase += ((time - previous) * 2 * Math.PI) / 8000;
    previous = time;
    ctx.clearRect(-163, -163, 326, 326);
    const progress = state.timer ? Math.max(0, Math.min(1, 1 - left() / state.timer.total)) : 0;
    for (let layer = 0; layer < 24; layer++) {
      const t = layer / 23;
      ctx.beginPath();
      for (let step = 0; step < 180; step++) {
        const a = (step * Math.PI) / 90;
        const radius = 143 + 9 * Math.sin(a * 3 + wavePhase + t * 3.8) +
          3 * Math.cos(a * 5 - wavePhase + t * 2) + 12 * (t - .5);
        ctx.lineTo(radius * Math.cos(a), radius * Math.sin(a));
      }
      ctx.closePath();
      ctx.lineWidth = .8;
      ctx.globalAlpha = (.13 + .22 * t) * (t <= progress ? 1 : .45);
      ctx.stroke();
    }
    if ((!state.timer || state.timer.until) && !reduceMotion.matches) waveFrame = requestAnimationFrame(paint);
  }
  paint(performance.now());
}
reduceMotion.addEventListener("change", drawWave);

function faceOptions(preview = false) {
  const names = {
    wave: copy("Волна", "Wave"),
    ring: copy("Кольцо", "Ring"),
    minimal: copy("Минимал", "Minimal"),
  };
  return `<div class="faces ${preview ? "previews" : ""}" role="group" aria-label="${copy("Циферблат", "Timer face")}">${Object.entries(
    names,
  )
    .map(
      ([key, label]) =>
        `<button data-action="face:${key}" aria-pressed="${state.face === key}">${preview ? `<i class="${key}">${state.duration}</i>` : ""}${label}</button>`,
    )
    .join("")}</div>`;
}
const shortcuts = cycles;
function quickCycles() {
  const standard = shortcuts.some(
    ([w, r]) => state.duration === w && state.rest === r,
  );
  const list = standard
    ? shortcuts
    : [...shortcuts.slice(0, 2), [state.duration, state.rest]];
  return `<div class="quick-cycles">${list
    .map(([w, r], i) => {
      const selected = state.duration === w && state.rest === r;
      return `<button class="${selected ? "cycle-link" : ""}" data-action="${selected ? "routines" : "shortcut:" + i}" aria-pressed="${selected}" ${state.timer ? "disabled" : ""}>${w} / ${r}</button>`;
    })
    .join("")}</div>`;
}
function focusSetup() {
  show(`<h2>${copy("Параметры фокуса", "Focus settings")}</h2><div class="stack native-focus-setup">
 ${tasks()}
 <div class="focus-setup-row">${timePicker("duration", "duration", state.duration)}${button("routines", cycleText(), "quiet")}</div>
 ${quickCycles()}
 <h3 class="sheet-label">${copy("Режим", "Mode")}</h3><div class="pref-options">${["focus", "short", "long"].map((k) => `<button class="routine" data-action="phase:${k}" aria-pressed="${state.phase === k}"><span class="grow">${phaseName(k)}</span>${mins(phaseMinutes(k))}${icon("tick")}</button>`).join("")}</div>
 <h3 class="sheet-label">${copy("Циферблат", "Timer face")}</h3>${faceOptions()}
 ${button("cancel", t("doneAction"), "quiet")}
 </div>`, "focus-setup");
}
function focus() {
  const timer = state.timer, phase = timer?.phase || state.phase, rest = phase !== "focus";
  const chosen = focusOptions().find((p) => p.id === state.taskId);
  const subject = rest ? phaseName(phase) :
    timer?.item?.id && timer.item.id !== "focusTitle" ? title(timer.item) :
    focusDraft ? title(focusDraft.item) : chosen ? title(chosen.item) :
    copy("Свободный фокус", "Free focus");
  const status = timer ? (timer.until ? copy("Сессия идёт", "Session running") : copy("Сессия на паузе", "Session paused")) : phaseName(phase);
  const time = `<span class="timer" ${timer ? 'id="digits"' : ""}>${timer ? digits(left()) : digits(phaseMinutes(phase) * minute)}</span>`;
  const start = timer
    ? button("pause", icon(timer.until ? "pause" : "play") +
        (timer.until ? t("pauseItem") : copy("Продолжить", "Resume")), "primary")
    : state.active ? button("go:0", t("activityRunning"), "primary")
    : button("run", icon("play") + copy("Начать", "Start"), "primary");
  const options = copy("Параметры фокуса", "Focus settings");
  const history = state.history.filter((e) => e.focus && day(e.start) === today());
  return `<section class="focus native-focus">
 <div class="focus-head"><h2>${subject}</h2></div>
 <div class="dial ${state.face}">${state.face === "wave" ? '<canvas aria-hidden="true"></canvas>' : ""}<div class="readout"><small class="focus-status">${status}</small>${time}</div></div>
 <div class="focus-foot"><div class="start-row">${start}${timer ?
    button("stop", icon("stopSquare") + copy("Завершить", "Finish"), "native-transport") :
    !state.active ? iconButton("focusSetup", "sliders", options, "round native-transport") : ""}</div>
 ${!timer && rest && !state.active ? button("phase:focus", copy("Вернуться к фокусу", "Back to focus"), "quiet") : ""}
 </div></section>${historyList(history)}`;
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
  const included = new Set(dates);
  if (kind === "activity") {
    const rows = [], sessions = new Map();
    for (const e of state.history) {
      const date = day(e.start);
      if (!included.has(date)) continue;
      if (!e.focus || (e.activity && !e.sessionID)) rows.push(e);
      else if (e.activity) {
        // Summarize linked focus fragments within each recorded calendar day.
        const key = JSON.stringify([date, e.sessionID]);
        if (!sessions.has(key)) {
          const row = { ...e, elapsed: 0 };
          rows.push(row);
          sessions.set(key, row);
        }
        sessions.get(key).elapsed += e.elapsed;
      }
    }
    return rows;
  }
  return state.history.filter(
    (e) => included.has(day(e.start)) && (kind === "all" || e.focus),
  );
}
function comparison(records) {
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
      : copy("Предыдущий период", "Previous period");
  const metric = (n) => (count ? n : Math.floor(n / minute));
  return `<small class="comparison">${count ? t("library") + " · " + current + " · " : ""}${period} · ${count ? prior : timeText(prior)} ${change(metric(current), metric(prior), period)}</small>`;
}
let progressDate, progressChart;
function dayDuration(elapsed) {
  const seconds = Math.floor(elapsed / 1000) % 60;
  if (!elapsed || !seconds && elapsed >= minute) return timeText(elapsed);
  const suffix = seconds ? seconds + copy(" с", " s") : copy("Меньше секунды", "Less than a second");
  return elapsed >= minute ? timeText(elapsed) + " " + suffix : suffix;
}
function activityBreakdown(records, total) {
  const groups = new Map();
  for (const e of records) {
    if (!(e.elapsed > 0) || !e.item) continue;
    const identity = e.item.id || e.item.name;
    const group = groups.get(identity) || { item: e.item, elapsed: 0 };
    group.elapsed += e.elapsed;
    groups.set(identity, group);
  }
  if (!groups.size) return `<p>${copy("В этот день нет записей по выбранной категории.", "No entries in this category on this day.")}</p>`;
  const ranked = [...groups.values()].sort((a, b) => b.elapsed - a.elapsed);
  const list = (items) => `<ul class="day-activities">${items.map(({ item, elapsed }) =>
    `<li><div><strong>${title(item)}</strong><span>${dayDuration(elapsed)}</span></div><i aria-hidden="true" style="--day-share:${(elapsed / total) * 100}%"></i></li>`
  ).join("")}</ul>`;
  return list(ranked.slice(0, 5)) + (ranked.length > 5
    ? `<details><summary>${copy("Остальные занятия", "Other activities")} · ${ranked.length - 5}</summary>${list(ranked.slice(5))}</details>` : "");
}
const progressDayLabel = (date, elapsed) => dateText(date) + " · " + dayDuration(elapsed);
function inspectDay(slider, point) {
  const plot = slider.parentElement;
  const bars = [...plot.querySelectorAll("[data-minutes]")];
  if (point !== undefined) {
    let nearest = Infinity, chosen = slider.valueAsNumber;
    bars.forEach((bar, i) => {
      const rect = bar.getBoundingClientRect();
      const distance = Math.abs(point - (rect.left + rect.width / 2));
      if (distance < nearest) {
        nearest = distance;
        chosen = i;
      }
    });
    slider.value = chosen;
  }
  const i = slider.valueAsNumber;
  const date = progressChart?.days[i], bar = bars[i];
  if (!date || !bar || progressDate === date) return;
  progressDate = date;
  const label = bar.getAttribute("aria-label");
  slider.setAttribute("aria-valuetext", label);
  plot.querySelector(".inspected")?.classList.remove("inspected");
  bar.classList.add("inspected");
  const detail = plot.closest(".report").querySelector("#progress-day-detail");
  detail.querySelector("output").textContent = label;
  detail.querySelector(".day-detail-rows").innerHTML =
    activityBreakdown(progressChart.byDay.get(date), progressChart.values[i]);
}
function streakBadge() {
  const active = new Set(
    state.history.filter((e) => e.elapsed > 0).map((e) => day(e.start)),
  );
  const date = new Date();
  if (!active.has(today())) date.setDate(date.getDate() - 1);
  let n = 0;
  while (active.has(day(date.getTime()))) {
    n++;
    date.setDate(date.getDate() - 1);
  }
  return n ? `<span class="streak">${icon("flame")}${copy("Серия", "Streak")} · ${n}</span>` : "";
}
function progress() {
  const days = recentDays(range);
  const records = entriesFor(days);
  const total = (list) => list.reduce((sum, e) => sum + e.elapsed, 0);
  const byDay = new Map(days.map((date) => [date, []]));
  for (const entry of records) byDay.get(day(entry.start))?.push(entry);
  const values = days.map((date) => total(byDay.get(date)));
  progressChart = { days, values, byDay };
  if (!byDay.has(progressDate)) progressDate = days.at(-1);
  const selected = days.indexOf(progressDate);
  const selectedLabel = progressDayLabel(progressDate, values[selected]);
  const max = Math.max(1, ...values);
  const segments = [1, 7, 30, 56]
    .map((n) =>
      button(
        "range:" + n,
        n === 1
          ? copy("День", "Day")
          : n === 56
            ? copy("8 недель", "8 weeks")
            : t(n === 7 ? "week" : "month"),
        range === n ? "selected" : "",
      ),
    )
    .join("");
  const plans = state.plans.filter((p) => days.includes(p.date));
  const sessions = records.filter((e) => e.focus);
  const logged = total(records);
  const breakdown = records.length ? `<section class="breakdown">
 <h3>${copy("Распределение категорий", "Category breakdown")}</h3>
 ${["desktopHistoryPlanned", "desktopHistorySpontaneous", "focusTitle"].map((key, index) => {
   const subset = records.filter((e) => (e.planID ? 0 : e.focus ? 2 : 1) === index);
   if (!subset.length) return "";
   const elapsed = total(subset);
   return `<div class="distribution"><div class="row"><div class="grow">${t(key)}</div>${timeText(elapsed)} (${Math.round((100 * elapsed) / Math.max(logged, 1))}%)</div><progress max="${Math.max(1, logged)}" value="${elapsed}"></progress></div>`;
 }).join("")}
 </section>` : "";

  return `<div class="segments">${segments}</div><section class="report">
 ${picker("kind", "category", ["all", "activity", "focus"], kind, (k) => t({ all: "all", activity: "library", focus: "focusTitle" }[k]))}
 <div class="report-total"><small>${copy("Учтённое время", "Time logged")}</small><h2>${timeText(logged)}</h2></div>
 ${comparison(records)}
 ${logged ? "" : `<div class="report-empty"><p>${copy("За этот период записей нет.", "No entries for this period.")}</p>${kind === "activity" ? button("go:1", t("desktopPlanner"), "primary") : state.timer ? "" : button("actions", copy("Быстрые действия", "Quick actions"), "primary")}</div>`}
 <div class="chart ${range === 7 ? "week-chart" : ""}" ${range === 1 || !logged ? "hidden" : ""}>${values.map((v, i) => `<div role="img" data-minutes="${v ? Math.floor(v / minute) : ""}" aria-label="${progressDayLabel(days[i], v)}" style="--level:${(v / max) * 100}%" class="${v ? "recorded" : ""}${i === selected ? " inspected" : ""}"></div>`).join("")}
 <input type="range" min="0" max="${days.length - 1}" value="${selected}" aria-label="${copy("Время по дням", "Time by day")}" aria-valuetext="${selectedLabel}" aria-controls="progress-day-detail" name="inspectDay"></div>
 ${range === 7 && logged ? `<div class="week-legend" aria-hidden="true">${days.map((d) => `<span>${new Date(d).toLocaleDateString(locale, { weekday: "short" })}</span>`).join("")}</div>` : ""}
 <div class="actions" ${!logged || range === 1 ? "hidden" : ""}><small class="grow">${dateText(days[0])}</small><small>${t("todayTitle")}</small></div>
 ${range === 30 && kind === "all" && records.length ? `<small>${copy("Дней с учтённым временем", "Days with time logged")} · ${values.filter(Boolean).length} / 30</small>` : ""}
 ${logged ? `<section class="day-detail" id="progress-day-detail"><h3>${copy("Время по занятиям", "Time by activity")}</h3>
 <output class="day-readout">${selectedLabel}</output>
 <div class="day-detail-rows">${activityBreakdown(byDay.get(progressDate), values[selected])}</div></section>` : ""}
 </section>${breakdown}
 <div class="milestones"><section><small>${copy("Выполнение плана", "Plan completion")}</small><strong>${plans.length ? Math.round((plans.filter((p) => p.done).length / plans.length) * 100) + "%" : "—"}</strong></section><section><small>${copy("Средняя сессия", "Average session")}</small><strong>${sessions.length ? timeText(total(sessions) / sessions.length) : "—"}</strong></section></div>
 ${kind === "all" && state.history.some((entry) => entry.elapsed > 0) ? overview(true) : ""}${kind === "all" ? goals(range) : ""}`;
}
let updateAvailable = false;
function updateMessage() {
  return copy(
    "Доступна новая версия. Закрой все окна Focuselle и открой приложение снова.",
    "Update available. Close all Focuselle windows and reopen the app.",
  );
}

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
function phaseName(phase) {
  return phase === "long"
    ? copy("Длинный перерыв", "Long break")
    : phase === "short"
      ? copy("Перерыв", "Break")
      : t("focusTitle");
}
function phaseMinutes(phase) {
  return phase === "long"
    ? 15
    : phase === "short"
      ? state.rest
      : state.duration;
}
function cycleText() {
  return state.duration + " / " + state.rest;
}
function chooseCycle(work, rest) {
  state.duration = work;
  state.rest = rest;
  state.phase = "focus";
}
function showCycles() {
  const rows = [...cycles, ...state.customCycles]
    .map(
      ([work, rest], i) =>
        `<div class="cycle-row"><button type="button" class="routine" data-action="cycle:${i}" aria-pressed="${work === state.duration && rest === state.rest}"><span class="grow">${work} / ${rest}</span>${icon("tick")}</button>${i >= cycles.length ? iconButton("editCycle:" + i, "art", copy("Изменить", "Edit") + " " + work + " / " + rest, "quiet") + button("removeCycle:" + i, copy("Удалить", "Delete"), "quiet") : ""}</div>`,
    )
    .join("");
  show(`<h2>${copy("Фокус и перерыв", "Focus and break")}</h2><div class="pref-options">${rows}</div>
 <form id="cycle-form" class="stack"><div class="cycle-fields">
 <label>${copy("Фокус, мин", "Focus, min")}<input type="number" inputmode="numeric" name="work" min="1" max="240" required value="${state.duration}"></label>
 <label>${copy("Перерыв, мин", "Break, min")}<input type="number" inputmode="numeric" name="rest" min="1" max="120" required value="${state.rest}"></label></div>
 <button class="primary">${copy("Сохранить цикл", "Save cycle")}</button></form>`);
}
const segments = (name, label, values, format) =>
  `<div class="setting-options" role="group" aria-label="${label}">${values.map((value) => `<button data-action="${name}:${value}" aria-pressed="${state[name] === value}">${format(value)}</button>`).join("")}</div>`;
prefs.addEventListener("close", () => {
  if (page === 4) {
    page = settingsOrigin;
    render();
    (main.querySelector(".more-utility [data-action='go:4']") || nav.querySelector(".quick-menu"))?.focus({ preventScroll: true });
  }
});
function settings() {
  const end = [state.endHour % 24, state.endMinute || 0]
    .map((n) => String(n).padStart(2, "0"))
    .join(":");
  const options = Object.keys(preferenceValues)
    .map((key) => {
      const values = state[key];
      const summary = values.length
        ? values.slice(0, 2).map(t).join(", ") +
          (values.length > 2 ? " +" + (values.length - 2) : "")
        : copy("Выбрать", "Choose");
      return `<button data-action="list:${key}" aria-haspopup="dialog">${icon(key === "interests" ? "heart" : "work")}<span>${listTitle(key)}</span><small>${summary}${icon(values.length ? "arrow" : "plus")}</small></button>`;
    })
    .join("");
  return `<div class="choice-head">${grip("closePrefs")}</div><div class="preferences">
 <div><h2 id="prefs-heading" tabindex="-1" autofocus>${t("preferences")} Focuselle</h2><p>${copy("Персонализация и ритм дня", "Personalization and daily rhythm")}</p></div>
 <div class="rhythm"><h3>${copy("Суточный ритм продуктивности", "Daily productivity rhythm")}</h3><canvas class="living" aria-hidden="true"></canvas>
 <div class="day-times"><label><span>${t("desktopDayEnd")}</span><input type="time" required name="dayEnd" value="${end}"></label>
 ${timePicker("window", copy("Свободное время", "Free time"), state.window)}</div></div>
 <div><h3>${copy("Стиль таймера фокуса", "Focus timer style")}</h3>${faceOptions(true)}</div>
 <div><h3>${copy("Основной интервал работы", "Focus duration")}</h3><div class="work-lengths">${[25, 45, 50, 90].map((n) => `<button data-action="workLength:${n}" aria-pressed="${state.duration === n}" ${state.timer ? "disabled" : ""}>${mins(n)}</button>`).join("")}</div></div>
 <label class="pref-toggle"><span>${copy("Аудио-обратная связь", "Audio feedback")}<small>${copy("Звук перехода между интервалами", "Sound when the interval changes")}</small></span><input type="checkbox" role="switch" name="sound" ${state.sound ? "checked" : ""}></label>
 ${button("return", copy("Сохранить и закрыть", "Save and close"), "primary")}
 <div class="session-prefs">
 ${button("routines", '<span class="grow">' + copy("Фокус и перерыв", "Focus and break") + "</span>" + cycleText() + icon("arrow"), "choose-routine", !!state.timer)}
 <label class="pref-toggle"><span>${copy("Автопереход", "Auto-advance")}<small>${copy("Чередовать фокус и перерывы", "Alternate focus and breaks")}</small></span><input type="checkbox" role="switch" name="autoAdvance" ${state.autoAdvance ? "checked" : ""}></label></div>
 <div class="personal-links">${options}</div>
 ${state.hidden.length ? button("restore", icon("refresh") + t("resetHidden"), "quiet") : ""}
 <div class="look">
 <h2>${copy("Оформление", "Appearance")}</h2>
 <div class="skins" role="group" aria-label="${copy("Тема", "Theme")}">${["systemMode", "lightMode", "darkMode"].map((mode) => `<button data-action="theme:${mode}" aria-pressed="${state.theme === mode}"><span class="sample ${mode}" aria-hidden="true"><i></i><i></i>${dayWave}<b></b></span>${mode === "systemMode" ? copy("Авто", "Auto") : t(mode)}</button>`).join("")}</div>
 <label class="pref-toggle"><span>${copy("Цветные акценты", "Color accents")}<small>${state.appearance === "classic" ? copy("Classic · только оттенки серого", "Classic · grayscale only") : copy("В календаре и статистике", "Calendar and stats")}</small></span><input type="checkbox" role="switch" name="accent" ${state.appearance === "ios" ? "checked" : ""}></label>
 <h2>${copy("Язык", "Language")}</h2>
 ${segments("language", copy("Язык", "Language"), ["auto", "ru", "en"], (k) => (k === "auto" ? copy("Авто", "Auto") : k === "ru" ? "Русский" : "English"))}
 </div>
 <h3>${copy("План на Mac и телефоне", "Plan on Mac and phone")}</h3>
 <p>${t("planScope")}</p><div class="transfer">${button("importPlan", t("planImport"))}${button("exportPlan", t("planExport"))}</div><input hidden type="file" name="planFile" accept=".json,application/json"><p id="transfer-status" role="status"></p><button hidden type="button" data-action="retryPlanImport">${copy("Повторить сохранение", "Retry saving")}</button>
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
  return `<div class="catalog catalog-page">
  <div class="catalog-search">
    <label>${icon("search")}<input type="search" name="search" aria-label="${t("search")}" placeholder="${t("search")}" value="${escapeHTML(query)}"></label>
    <button type="button" class="catalog-clear" data-action="clearCatalogQuery" aria-label="${copy("Очистить запрос", "Clear search query")}" ${query ? "" : "hidden"}>${icon("x")}</button>
  </div>
  <div class="catalog-controls">
    <div class="catalog-scope" role="group" aria-label="${copy("Фильтры", "Filters")}">
      ${picker("filter", copy("Показать", "Show"), ["all", "match", "saved", "mine"], filter, (k) => k === "all" ? copy("Все занятия", "All activities") : t(k))}
      ${picker("category", "category", ["all", ...categories], category, (k) => k === "all" ? copy("Все категории", "All categories") : t(k))}
      ${filter === "match" ? `<button type="button" data-action="catalogConditions" class="catalog-filter-toggle" aria-label="${copy("Силы и свободное время", "Energy and free time")} · ${t(levels[state.energy])}, ${mins(state.window)}" aria-expanded="${catalogConditionsOpen}" aria-controls="catalog-conditions">${icon("sliders")}</button>` : ""}
    </div>
    ${filter === "match" && !catalogConditionsOpen ? `<small class="catalog-match-summary">${t(levels[state.energy])} · ${mins(state.window)}</small>` : ""}
    ${filter === "match" ? `<div class="catalog-conditions" id="catalog-conditions" role="group" aria-label="${copy("Условия подбора", "Matching conditions")}" ${catalogConditionsOpen ? "" : "hidden"}>${context()}</div>` : ""}
  </div>
  <div id="rows">${rows()}</div>
 </div>`;
}
function updateCatalogQuery(input) {
  query = input.value;
  const clear = main.querySelector("[data-action=clearCatalogQuery]");
  if (clear) clear.hidden = !query;
  main.querySelector("#rows").innerHTML = rows();
}
dialog.addEventListener("close", () => {
  if (dialog.open) return;
  const opener = moreChild;
  moreChild = "";
  if (page === morePage && opener)
    [...main.querySelectorAll("[data-action]")].find((control) => control.dataset.action === opener)
      ?.focus({ preventScroll: true });
});
function show(content, sheet = moreChild ? "more-child" : "") {
  dialog.dataset.sheet = sheet;
  dialog.innerHTML = '<div class="stack">' + content + "</div>";
  const heading = dialog.querySelector("h2");
  const head = document.createElement("div");
  head.className = "choice-head";
  heading.before(head);
  const editorSheet = ["quick-add", "log-time"].includes(sheet);
  if (!editorSheet) head.innerHTML = grip("cancel");
  head.append(heading);
  if (editorSheet) head.insertAdjacentHTML("beforeend", button("cancel", copy("Отмена", "Cancel"), "quiet quick-cancel"));
  if (sheet === "more-child" || sheet === "focus-setup" || sheet === "catalog-activity") {
    const actions = document.createElement("div");
    actions.className = "sheet-heading-actions";
    if (sheet === "more-child")
      actions.innerHTML += iconButton("backMore", "back", copy("Назад в Ещё", "Back to More"), "round sheet-back");
    actions.innerHTML += iconButton("cancel", "x", copy("Закрыть", "Close"), "round sheet-exit");
    head.append(actions);
  }
  heading.id = "dialog-title";
  heading.tabIndex = -1;
  dialog.setAttribute("aria-labelledby", heading.id);
  present(dialog);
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
      timePicker("minutes", "duration", item.minutes || 15) +
      picker("energy", "energy", [0, 1, 2], item.energy, (i) => t(levels[i])) +
      picker("resource", "resources", resources, item.resource) +
      "</div>" +
      '<button class="primary">' +
      t("saveItem") +
      "</button></form>",
  );
}
function focusOptions() {
  const { open, current, free } = agenda();
  return open.filter(
    (p) => p === current || (!p.time && p.item.minutes <= free),
  );
}
function taskItem(id, name, minutes) {
  return {
    id,
    name,
    minutes,
    energy: 1,
    category: "work",
    resource: "none",
    detail: "",
  };
}
function tasks() {
  const ids = ["", ...focusOptions().map((p) => p.id)];
  const taskPicker = picker("taskId", "task", ids, state.taskId, (id) =>
    id ? title(findPlan(id).item) : t("noTask"),
  );
  return `<div class="task-row">${ids.length === 1 ? button("newTask", copy("Глубокий фокус", "Deep focus"), "create-task").replace("<button", `<button aria-label="${copy("Добавить задачу", "Add a task")}"`) : taskPicker + iconButton("newTask", "plus", t("newItem"))}</div>`;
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
let audio;
function prepareSound() {
  if (!state.sound || !window.AudioContext) return;
  try {
    audio ??= new AudioContext();
    if (audio.state === "suspended") audio.resume().catch(() => {});
  } catch {
    /* Audio may be unavailable in standalone mode. */
  }
}
function chime(next) {
  if (!state.sound || audio?.state !== "running") return;
  const tone = audio.createOscillator(),
    gain = audio.createGain(),
    now = audio.currentTime;
  tone.frequency.value = next === "focus" ? 880 : 660;
  gain.gain.setValueAtTime(0, now);
  gain.gain.linearRampToValueAtTime(0.12, now + 0.02);
  gain.gain.exponentialRampToValueAtTime(0.0001, now + 0.85);
  tone.connect(gain).connect(audio.destination);
  tone.start(now);
  tone.stop(now + 0.9);
}
function startPhase(phase, item, link) {
  const total = phaseMinutes(phase) * minute,
    start = Date.now();
  state.phase = phase;
  state.timer = {
    ...link,
    phase,
    item,
    total,
    remaining: total,
    until: start + total,
    start,
  };
}
function activityLink(timer) {
  if (!timer.activity) return;
  return { activity: true, planID: timer.planID, sessionID: timer.sessionID };
}
function stop(final = true) {
  const timer = state.timer;
  const elapsed = timer.total - left();
  if ((timer.phase || "focus") === "focus" && elapsed > 0)
    state.history.push({
      ...activityLink(timer),
      item: timer.item,
      start: timer.start,
      elapsed,
      focus: true,
      complete: elapsed === timer.total,
    });
  if (final && timer.activity) {
    const records = state.history.filter(
      (e) => e.sessionID === timer.sessionID,
    );
    if (records.length) {
      records.at(-1).finished = true;
      const plan = findPlan(timer.planID);
      if (plan) {
        plan.done = true;
        plan.actual = Math.floor(sum(records.map((e) => e.elapsed)) / minute);
      }
    }
    if (page === 2) page = 0;
  }
  state.timer = null;
  state.phase = "focus";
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
    const { phase = "focus", item } = state.timer;
    const link = activityLink(state.timer);
    const next = phase === "focus" ? "short" : "focus";
    if (
      link &&
      phase !== "focus" &&
      sum(
        state.history
          .filter((e) => e.sessionID === link.sessionID)
          .map((e) => e.elapsed),
      ) >=
        item.minutes * minute
    ) {
      stop();
      chime(next);
      save();
      render();
      return;
    }
    stop(false);
    state.phase = next;
    // A delayed wake starts one full interval, never retroactive focus time.
    if (link) {
      startPhase(next, item, link);
      if (!state.autoAdvance) state.timer.until = null;
    } else if (state.autoAdvance) startPhase(next, item);
    chime(next);
    save();
    render();
    return;
  }
  if (state.timer)
    document.querySelectorAll("#digits,#mini,[data-more-remaining]")
      .forEach((el) => (el.textContent = digits(left())));
  const active = document.querySelector("#activityTime");
  if (state.timer) {
    const dial = main.querySelector(".dial");
    if (dial)
      dial.style.setProperty(
        "--progress",
        (1 - left() / state.timer.total) * 360 + "deg",
      );
  }
  if (active)
    active.textContent = digits(
      state.active.watch
        ? Math.floor(elapsedActive() / 1000) * 1000
        : state.active.end - Date.now(),
    );
}
const dockActions = ["go:0", "go:1", "go:3", "actions"];
function renderDock() {
  if (!nav.classList.contains("dock")) {
    nav.classList.add("dock");
    nav.innerHTML = dockActions.map((action, slot) => {
      const glyph = slot === 3 ? icon("more") :
        `<svg viewBox="0 0 24 24" aria-hidden="true">${tabs[[0, 1, 3][slot]]}</svg>`;
      return `<button type="button" data-action="${action}"${slot === 3 ? ' class="quick-menu"' : ""}>${glyph}</button>`;
    }).join("");
  }
  const slot = page === 0 ? 0 : page === 1 ? 1 : page === 3 ? 2 : 3;
  const labels = [t(pages[0]), copy("План", "Plan"), t(pages[3]), copy("Ещё", "More")];
  nav.style.setProperty("--tab", slot);
  nav.hidden = false;
  nav.classList.toggle("settings", page === 4);
  nav.setAttribute("aria-label", copy("Разделы Focuselle", "Focuselle sections"));
  [...nav.children].forEach((control, index) => {
    control.setAttribute("aria-label", labels[index]);
    control.title = labels[index];
    if (index === slot) control.setAttribute("aria-current", page === 2 || page === 4 ? "location" : "page");
    else control.removeAttribute("aria-current");
  });
}
const interfaceMotion = new WeakMap();
function clearInterfaceMotion(target) {
  interfaceMotion.get(target)?.cancel();
  interfaceMotion.delete(target);
}
function revealInterface(target, { offset = 0, duration = 155, opacity = .81 } = {}) {
  if (!target || !allowsPressMotion() || !target.animate) return;
  clearInterfaceMotion(target);
  const frames = offset
    ? [{ opacity, transform: `translateY(${offset}px)` }, { opacity: 1, transform: "translateY(0)" }]
    : [{ opacity }, { opacity: 1 }];
  const animation = target.animate(frames, { duration, easing: "cubic-bezier(.2,.8,.25,1)" });
  interfaceMotion.set(target, animation);
  animation.finished.then(() => {
    if (interfaceMotion.get(target) === animation) interfaceMotion.delete(target);
  }, () => {});
}
let renderedView;
const routeActions = new Set(["go", "actions", "back", "catalog", "planToday", "outside", "tomorrow", "begin", "start", "finish", "run", "stop", "watch", "pom", "done", "skipBreak", "startBreak", "report"]);
function render(moveFocus = false, intent = "") {
  const view = page === 1 && showCatalog ? (outside ? "outside" : "catalog") : page;
  const routeChanged = renderedView !== undefined && view !== renderedView;
  if (routeChanged) clearInterfaceMotion(main);
  renderedView = view;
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
  main.dataset.page = page === morePage ? "more" : pages[page] || "settings";
  document.documentElement.dataset.appearance = state.appearance;
  renderDock();
  if (page === 4) {
    const opening = !prefs.open;
    if (opening) main.prepend(prefs);
    const top = prefs.scrollTop;
    prefs.innerHTML = settings();
    showPlanImportStatus();
    document.title = t("preferences") + " · Focuselle";
    if (opening) present(prefs);
    else if (attributes.length && !dialog.open && !choices.open) restoreFocus();
    prefs.scrollTop = opening ? 0 : top;
    drawLiving();
    tick();
    return;
  }
  const catalogOpen = page === 1 && showCatalog;
  const name = catalogOpen
    ? t(outside ? "desktopHistorySpontaneous" : "library")
    : page === morePage
      ? copy("Ещё", "More")
    : page === 1
      ? copy("План", "Plan")
      : page === 3
        ? copy("Прогресс", "Progress")
        : t(pages[page] || "preferences");
  document.title = name + " · Focuselle";
  const catalogNavigation = catalogOpen
    ? `<header class="catalog-navigation">
        ${iconButton("back", "back", copy("Назад", "Back") + " · " + (quickCatalogDraft ? copy("Новое занятие", "New activity") : catalogOrigin === 0 ? t("todayTitle") : copy("План", "Plan")), "round catalog-done")}
        <h1>${name}</h1>
        ${iconButton("edit", "plus", copy("Создать занятие", "Create activity"), "round catalog-create")}
      </header>` : "";
  const control = page === 1
      ? onDay(selectedDay).length ? iconButton("quickAdd", "plus", t("desktopPlannerAdd"), "round primary") : ""
      : page === 3
        ? streakBadge()
        : "";
  const eyebrow =
    !catalogOpen && page === 1
      ? copy("Неделя ", "Week ") + weekNumber(selectedDay)
      : page === 3
        ? ""
        : "";
  const previousSegment = main.querySelector(".segments .selected")?.offsetLeft;
  main.innerHTML =
    (catalogOpen ? catalogNavigation : page && page !== morePage
      ? `<header class="${page === 2 ? "sr" : ""}"><div>${eyebrow ? `<small>${eyebrow}</small>` : ""}<h1>${name}</h1></div>${control}</header>`
      : "") +
    (navigator.onLine || page === 0 || page === morePage
      ? ""
      : '<p class="offline">' + t("offline") + "</p>") +
    (busy() && page !== 0 && page !== 2 && page !== morePage
      ? '<div class="session-bar">' +
        (state.timer
          ? button(
              "go:2",
              icon("timer") +
                '<span class="grow">' +
                (state.timer.activity
                  ? title(state.timer.item)
                  : phaseName(state.timer.phase)) +
                (state.timer.until ? "" : " · " + copy("Пауза", "Paused")) +
                '</span><span id="mini"></span>' +
                icon("arrow"),
              "mini-session",
            )
          : button(
              "go:0",
              icon("timer") +
                '<span class="grow">' +
                title(state.active.item) +
                '</span><span id="activityTime"></span>',
              "mini-session",
            )) +
        (state.timer || state.active.watch
          ? iconButton(
              state.timer ? "pause" : "pauseWatch",
              (state.timer ? !state.timer.until : state.active.pausedAt)
                ? "play"
                : "pause",
              (state.timer ? !state.timer.until : state.active.pausedAt)
                ? copy("Продолжить", "Resume")
                : t("pauseItem"),
            )
          : "") +
        "</div>"
      : "") +
    (page === morePage ? moreView : [todayView, catalogOpen ? library : planner, focus, progress][page])();
  if (routeChanged && routeActions.has(intent)) {
    if (catalogOpen) revealInterface(main.querySelector(".catalog-page"), { offset: 7, duration: 185 });
    else revealInterface(main, { duration: 175, opacity: .84 });
  } else if (intent === "date" && page === 1 && !catalogOpen) {
    revealInterface(main.querySelector(".calendar-summary"));
    revealInterface(main.querySelector(".queue"));
  } else if (["range", "kind", "report"].includes(intent) && page === 3) {
    revealInterface(main.querySelector(".report"), { opacity: .76 });
  } else if (intent === "catalogFilters" && catalogOpen) {
    revealInterface(main.querySelector("#rows"));
  } else if (intent === "catalogConditions" && catalogConditionsOpen && catalogOpen) {
    revealInterface(main.querySelector(".catalog-conditions"), { offset: 4 });
  }
  main
    .querySelectorAll(".segments button")
    .forEach((el) =>
      el.setAttribute("aria-pressed", el.classList.contains("selected")),
    );
  const selected = main.querySelector(".segments .selected");
  selected?.insertAdjacentHTML(
    "afterbegin",
    '<i class="indicator" aria-hidden="true"></i>',
  );
  if (selected && previousSegment != null && (intent === "range" || intent === "report") && allowsPressMotion()) {
    const shift = previousSegment - selected.offsetLeft;
    if (shift)
      selected
        .querySelector(".indicator")
        .animate(
          [
            { transform: "translateX(" + shift + "px)" },
            { transform: "translateX(0)" },
          ],
          { duration: 280, easing: "cubic-bezier(.2,0,0,1)" },
        );
  }
  drawLiving();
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
  selection = null;
  state.active = {
    item,
    start,
    watch: true,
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
  const actionControl = event.target.closest("[data-action]");
  const action = actionControl?.dataset.action;
  if (!action) return;
  const [key, id, refID] = action.split(":");
  if (["addToday", "suggest", "logTime"].includes(key) && actionControl.closest(".more-page")) {
    moreChild = key;
    moreFeedback = "";
  }
  const item = all().find((i) => i.id === id);
  const p = state.plans.find((p) => p.id === id);
  const previous = page;
  if (key === "editCycle") {
    const form = dialog.querySelector("#cycle-form");
    const [work, rest] = state.customCycles[Number(id) - cycles.length];
    form.dataset.index = Number(id) - cycles.length;
    form.elements.work.value = work;
    form.elements.rest.value = rest;
    form.querySelector(".primary").textContent = copy(
      "Сохранить изменения",
      "Save changes",
    );
    form.elements.work.focus();
    form.elements.work.select();
    return;
  }
  if (dialog.open) dismiss(dialog);
  switch (key) {
    case "return":
      dismiss(prefs);
      return;
    case "importPlan":
      prefs.querySelector("[name=planFile]").click();
      return;
    case "retryPlanImport":
      if (planImportReceipt && unsaved && !pendingWrites) save();
      return;
    case "exportPlan":
      return exportPlan();
    case "remind":
      if (p?.time) return calendarEvent(p);
      return;
    case "tomorrow":
      selectedDay = day(new Date().setHours(36, 0, 0, 0));
      page = 1;
      showCatalog = false;
      break;
    case "backMore":
      return; // Closing the child sheet reveals More with its original scroll position.
    case "actions":
      if (page !== morePage) moreFeedback = "";
      quickCatalogDraft = undefined;
      page = morePage;
      showCatalog = false;
      break;
    case "logTime":
      return logTime();
    case "suggest":
      if (!busy()) suggestions();
      return;
    case "addToday":
      selectedDay = today();
      return quickAdd();
    case "watch":
    case "pom":
    case "done": {
      const plan = id === "plan" ? findPlan(refID) : null;
      const activity =
        plan?.item || (id === "item" && all().find((i) => i.id === refID));
      if (!activity || busy() || plan?.done || (plan && plan.date !== today()))
        return;
      (state.modes ??= {})[activity.id] = key;
      if (key === "done") {
        record(
          {
            item: activity,
            start: Date.now(),
            elapsed: 0,
            manual: true,
            planID: plan?.id,
          },
          plan,
        );
        page = 0;
      } else if (key === "watch") begin(activity, plan);
      else {
        focusDraft = { item: activity, planID: plan?.id };
        state.phase = "focus";
        page = 2;
      }
      break;
    }
    case "pauseWatch": {
      const a = state.active;
      if (!a?.watch) return;
      if (a.pausedAt) {
        a.pauses = (a.pauses || 0) + Date.now() - a.pausedAt;
        delete a.pausedAt;
      } else a.pausedAt = Date.now();
      break;
    }
    case "go":
      quickCatalogDraft = undefined;
      if (!state.timer && !(id === "2" && actionControl.closest(".more-page"))) focusDraft = null;
      if (id === "4" && page !== 4) {
        settingsOrigin = page;
      }
      page = Number(id);
      showCatalog = false;
      outside = false;
      if (page !== 4) selectedDay = today();
      break;
    case "routines":
      if (!state.timer) showCycles();
      return;
    case "focusSetup":
      if (!state.timer) focusSetup();
      return;
    case "intervals":
      if (!state.timer)
        show(
          `<h2>${copy("Интервал", "Interval")}</h2><div class="pref-options">${["focus", "short", "long"].map((k) => `<button class="routine" data-action="phase:${k}" aria-pressed="${state.phase === k}"><span class="grow">${phaseName(k)}</span>${mins(phaseMinutes(k))}${icon("tick")}</button>`).join("")}</div>`,
        );
      return;
    case "skipBreak":
      if (!state.timer || (state.timer.phase || "focus") === "focus") return;
      if (page === morePage) page = 2;
      prepareSound();
      if (state.timer.activity) {
        startPhase("focus", state.timer.item, activityLink(state.timer));
        break;
      }
      startPhase("focus", state.timer.item);
      break;
    case "detailDay": {
      const output = main.querySelector(".month output");
      const label = actionControl.getAttribute("aria-label");
      const changed = output.hidden || output.textContent !== label;
      output.hidden = false;
      output.textContent = label;
      if (changed) revealInterface(output);
      return;
    }
    case "startBreak":
      if (!state.timer) return;
      {
        const { item } = state.timer;
        const link = activityLink(state.timer);
        stop(false);
        startPhase("short", item, link);
      }
      if (page === morePage) page = 2;
      break;
    case "shortcut":
      if (state.timer) return;
      chooseCycle(...shortcuts[id]);
      break;
    case "resetCycle":
      if (!state.timer) chooseCycle(25, 5);
      break;
    case "workLength":
      if (!state.timer) chooseCycle(Number(id), state.rest);
      break;
    case "cycle":
      if (state.timer) return;
      chooseCycle(...[...cycles, ...state.customCycles][Number(id)]);
      break;
    case "removeCycle": {
      if (state.timer) return;
      const [work, rest] = state.customCycles.splice(
        Number(id) - cycles.length,
        1,
      )[0];
      if (state.duration === work && state.rest === rest) chooseCycle(25, 5);
      break;
    }
    case "phase":
      if (id !== "focus" && !state.timer) focusDraft = null;
      if (state.timer) return;
      state.phase = id;
      break;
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
    case "quickAdd":
      return quickAdd();
    case "selectPlan":
      if (id === "focus") state.taskId = "";
      selection = { date: today(), id };
      break;
    case "planToday":
    case "outside":
    case "catalog": {
      const addForm = key === "catalog" && actionControl.closest("#quick-add");
      quickCatalogDraft = addForm && quickAddDraft ? {
        ...quickAddDraft,
        name: addForm.elements.namedItem("name").value,
        duration: Number(addForm.elements.quickDuration.value),
      } : undefined;
      if (key === "planToday") selectedDay = today();
      outside = key === "outside";
      catalogOrigin = quickCatalogDraft?.origin ?? (outside && (previous === 0 || previous === 1) ? previous : 1);
      catalogConditionsOpen = false;
      showCatalog = true;
      page = 1;
      filter = outside ? "match" : "all";
      query = "";
      category = "all";
      break;
    }
    case "catalogConditions":
      catalogConditionsOpen = !catalogConditionsOpen;
      render(false, "catalogConditions");
      return;
    case "clearCatalogQuery": {
      const input = main.querySelector("[name=search]");
      input.value = "";
      updateCatalogQuery(input);
      input.focus();
      return;
    }
    case "clearSearch":
      query = "";
      filter = "all";
      category = "all";
      render(false, "catalogFilters");
      main.querySelector("[name=search]").focus();
      return;
    case "back":
      page = catalogOrigin;
      showCatalog = false;
      outside = false;
      if (quickCatalogDraft) {
        const entry = quickCatalogDraft;
        quickCatalogDraft = undefined;
        selectedDay = entry.date;
        if (page === morePage) moreChild = "addToday";
        render(true);
        window.scrollTo(0, 0);
        return quickAdd(entry);
      }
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
      if (p && !p.done && p.date === today()) modes(p.item, p);
      return;
    case "begin":
      return modes(item);
    case "finish": {
      const active = state.active;
      if (!active) return;
      record(
        {
          ...active,
          elapsed: elapsedActive(),
        },
        state.plans.find((p) => p.id === active.planID),
      );
      state.active = null;
      break;
    }
    case "language":
    case "face":
    case "theme":
      state[key] = id;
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
      progressDate = today();
      range = Number(id) || 1;
      kind =
        id === "56" ? "focus" : ["activity", "focus"].includes(id) ? id : "all";
      page = 3;
      break;
    case "range":
      range = Number(id);
      break;
    case "run": {
      if (busy()) return;
      selection = null;
      const selectedPlan = focusOptions().find((p) => p.id === state.taskId);
      if (page === 2 && !focusDraft && selectedPlan && state.phase === "focus")
        focusDraft = { item: selectedPlan.item, planID: selectedPlan.id };
      prepareSound();
      if (page === 2 && focusDraft) {
        const { item, planID } = focusDraft;
        const plan = findPlan(planID);
        if (planID && (!plan || plan.done || plan.date !== today())) {
          focusDraft = null;
          page = 0;
          break;
        }
        startPhase("focus", item, {
          planID,
          sessionID: crypto.randomUUID(),
          activity: true,
        });
        focusDraft = null;
      } else
        startPhase(page === 2 ? state.phase : "focus", { id: "focusTitle" });
      page = 2;
      break;
    }
    case "pause":
      prepareSound();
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
      "planToday",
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
      "actions",
      "return",
      "date",
      "outside",
      "planToday",
      "catalog",
      "back",
      "report",
      "range",
    ].includes(key)
  )
    save();
  render(move, key);
  if (move) window.scrollTo(0, 0);
});
let chartGesture, chartKeyRepeat = false;
const userDisclosures = new WeakSet();
main.addEventListener("pointerdown", (event) => {
  chartGesture = event.target.name === "inspectDay" ?
    { slider: event.target, id: event.pointerId, x: event.clientX, y: event.clientY, date: progressDate, moved: false } : null;
});
main.addEventListener("pointermove", (event) => {
  if (chartGesture?.id !== event.pointerId) return;
  if (Math.hypot(event.clientX - chartGesture.x, event.clientY - chartGesture.y) > 8) chartGesture.moved = true;
});
main.addEventListener("pointercancel", () => { chartGesture = null; });
main.addEventListener("pointerup", (event) => {
  const gesture = chartGesture;
  chartGesture = null;
  if (gesture?.id !== event.pointerId || gesture.moved ||
      !gesture.slider.isConnected ||
      Math.hypot(event.clientX - gesture.x, event.clientY - gesture.y) > 8) return;
  // Mobile ranges commit on pointerup without necessarily dispatching click.
  inspectDay(gesture.slider, event.clientX);
  if (gesture.date !== progressDate)
    revealInterface(main.querySelector("#progress-day-detail"), { opacity: .73 });
});
main.addEventListener("keydown", (event) => {
  if (event.target.name === "inspectDay") chartKeyRepeat = event.repeat;
});
main.addEventListener("click", (event) => {
  const disclosure = event.target.closest("summary")?.parentElement;
  if (disclosure) userDisclosures.add(disclosure);
});
main.addEventListener("toggle", (event) => {
  const disclosure = event.target;
  if (!userDisclosures.delete(disclosure) || !disclosure.open) return;
  revealInterface(disclosure.querySelector(":scope > :not(summary)"), { opacity: .73 });
}, true);
main.addEventListener("input", (event) => {
  if (event.target.name === "inspectDay") {
    const previous = progressDate;
    inspectDay(event.target);
    if (!chartKeyRepeat && !document.documentElement.classList.contains("using-pointer") && previous !== progressDate)
      revealInterface(main.querySelector("#progress-day-detail"), { opacity: .73 });
  } else if (event.target.name === "search") updateCatalogQuery(event.target);
});
document.addEventListener("change", (event) => {
  const { name, value, checked } = event.target;
  const quickForm = event.target.closest("#quick-add");
  if (quickForm && (name === "quickPreset" || name === "quickDuration")) {
    syncQuickDuration(quickForm, Number(value));
    return;
  }
  if (!main.contains(event.target) && !event.target.closest(".native-focus-setup")) return;
  switch (name) {
    case "filter":
      filter = value;
      break;
    case "planFile":
      importPlan(event.target.files[0]);
      event.target.value = "";
      return;
    case "category":
      category = value;
      break;
    case "kind":
      kind = value;
      break;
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
    case "accent":
      state.appearance = checked ? "ios" : "classic";
      document.documentElement.dataset.appearance = state.appearance;
      event.target.closest("label").querySelector("small").textContent = checked
        ? copy("В календаре и статистике", "Calendar and stats")
        : copy("Classic · только оттенки серого", "Classic · grayscale only");
      save();
      return;
    case "energy":
    case "window":
    case "duration":
      if (name === "duration" && !state.timer) state.phase = "focus";
      state[name] = Number(value);
      break;
    case "autoAdvance":
    case "sound":
      state[name] = checked;
      if (name === "sound" && checked) prepareSound();
      save();
      return;
    case "taskId":
      state[name] = value;
      break;
    default:
      return;
  }
  if (!["filter", "category", "kind"].includes(name)) save();
  render(false, name === "kind" ? "kind" : ["filter", "category", "energy", "window"].includes(name) ? "catalogFilters" : "");
});
document.addEventListener("submit", (event) => {
  event.preventDefault();
  const form = event.target;
  if (form.closest("dialog.leaving")) return;
  const data = Object.fromEntries(new FormData(form));
  const p = state.plans.find((p) => p.id === form.dataset.id);
  if (form.id === "quick-add") {
    const name = data.name.trim();
    if (!name) {
      const field = form.elements.namedItem("name");
      field.setCustomValidity(copy("Введи название.", "Enter a name."));
      field.reportValidity();
      field.oninput = () => field.setCustomValidity("");
      return;
    }
    const item = {
      id: crypto.randomUUID(),
      name,
      category: "work",
      detail: "",
      resource: "none",
      energy: 1,
      minutes: Number(data.quickDuration),
    };
    if (!Number.isInteger(item.minutes) || item.minutes < 1 || item.minutes > 480) return;
    form.querySelector('[type="submit"]').disabled = true;
    state.own.unshift(item);
    state.plans.push({ ...newPlan(item), date: quickAddDraft?.date || selectedDay });
    if (page === morePage) moreFeedback = copy("Добавлено в план на сегодня", "Added to today’s plan");
    dismiss(dialog);
    save();
    render(true);
    return;
  }
  if (form.id === "cycle-form") {
    dismiss(dialog);
    if (state.timer) return;
    const work = Number(data.work),
      rest = Number(data.rest);
    if (form.dataset.index !== undefined)
      state.customCycles.splice(Number(form.dataset.index), 1);
    if (
      ![...cycles, ...state.customCycles].some(
        ([w, r]) => work === w && rest === r,
      )
    )
      state.customCycles.push([work, rest]);
    chooseCycle(work, rest);
    save();
    render();
    return;
  }
  if (form.id === "personalize") {
    const key = form.dataset.key;
    state[key] = new FormData(form).getAll(key);
    dismiss(dialog);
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
    const series = [];
    if (data.repeat) {
      for (let week = 1; week <= 4; week++) {
        const d = new Date(next.date);
        series.push({
          ...next,
          id: crypto.randomUUID(),
          date: day(d.setDate(d.getDate() + 7 * week)),
        });
      }
    }
    if (
      [next, ...series].some((plan) => clashes(plan, state.plans)) ||
      series.some((plan) =>
        state.plans.some(
          (other) =>
            other.id !== next.id &&
            other.item.id === next.item.id &&
            other.date === plan.date &&
            other.time === plan.time &&
            !other.done,
        ),
      )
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
    state.plans.push(...series);
    if (series.length && !state.habits.some((h) => h.item.id === next.item.id))
      state.habits.push({ item: next.item, checks: [] });
    selectedDay = next.date;
    showCatalog = false;
    page = 1;
    draft = null;
  } else if (form.id === "manual") {
    const item = all().find((i) => i.id === data.manualItem);
    const elapsed = Number(data.minutes);
    const submit = form.querySelector(".primary");
    if (!item || !Number.isInteger(elapsed) || elapsed < 1 || elapsed > 1440 || submit.disabled) return;
    submit.disabled = true;
    record({
      item,
      start: Date.now(),
      elapsed: elapsed * minute,
      manual: true,
    });
    if (page === morePage) moreFeedback = copy("Время добавлено в историю", "Time added to history");
    else page = 0;
  } else if (form.id === "log") {
    if (!p || p.done || runningPlan() === p.id) return;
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
      const item = taskItem(data.id, data.name, state.duration);
      const plan = { ...newPlan(item), date: today() };
      state.own.unshift(item);
      state.plans.push(plan);
      state.taskId = plan.id;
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
  if (dialog.open) dismiss(dialog);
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
  // Keep the original task snapshots for old sessions and migrate only once.
  if (!state.tasksMigrated && state.tasks?.length) {
    for (const task of state.tasks) {
      if (task.done || state.plans.some((p) => p.id === task.id)) continue;
      const item = taskItem(task.id, task.name, state.duration);
      state.plans.push({ ...newPlan(item), id: task.id, date: today() });
      if (!state.own.some((i) => i.id === item.id)) state.own.push(item);
    }
    state.tasksMigrated = true;
    save();
  }
  render();
  setInterval(tick, 1000);
  if (changes) changes.onmessage = sync;
  for (const sheet of [choices, dialog, prefs])
    sheet.addEventListener("close", sync);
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
