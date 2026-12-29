import * as cloud from "./account-sync.js";
import {fetchProEntitlement,isProEntitled} from "./pro-entitlement.js";
import {makeProPlan,isProPlanFresh} from "./pro-planner.js";
import {analyticsForPWA} from "./pro-analytics.js";
import {captureTemplate,previewTemplate,isTemplatePreviewFresh,templateDay} from "./pro-templates.js";
import * as proUI from "./pro-ui.js";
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
  ellipsis: '<circle cx="5" cy="12" r="1.2" fill="currentColor"/><circle cx="12" cy="12" r="1.2" fill="currentColor"/><circle cx="19" cy="12" r="1.2" fill="currentColor"/>',
  sun: '<circle cx="12" cy="12" r="4"/><path d="M12 2v3m0 14v3M2 12h3m14 0h3M5 5l2 2m10 10 2 2M5 19l2-2M17 7l2-2"/>',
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
  person: '<circle cx="12" cy="8" r="3"/><path d="M5 20v-2a7 7 0 0 1 14 0v2"/>',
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
const entryDay = entry => entry.cloudDay || day(entry.start);
const media = matchMedia("(prefers-color-scheme: dark)");
let settingsOrigin = 0;
let page = 0,
  range = 1,
  reportCustom = null,
  kind = "all",
  progressMode="time",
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
  proGoalPreferences: [],
  proTemplates: [],
  language: "auto",
  theme: "darkMode",
  appearance: "classic",
  nativeAppearance: 1,
  tabLabels: true,
  ...timerDefaults,
  duration: 25,
  taskId: "",
  timer: null,
};
const defaultState = structuredClone(state);
let workspaceKey = "v1";
let cloudSession = null, cloudStatus = "guest", cloudConflict = null, cloudGeneration = 0, cloudRunning = false, cloudScheduled = 0;
let proEntitlement=null, proLoading=false, proError=false, proRefreshGeneration=0, proLastChecked=0, proRepaint=false;
let proScreen="", proPlanDraft=null, proTemplateDraft=null;
const enabledKey = id => "focuselle:sync-enabled:" + id;
const accountKey = id => "account:" + cloud.project + ":" + id;
const recoveryKey = (key=workspaceKey) => "focuselle:pending:" + key;
function loadWorkspace(key) {
  return new Promise((resolve, reject) => {
    const get = db.transaction("day").objectStore("day").get(key);
    get.onsuccess = () => resolve(get.result);
    get.onerror = () => reject(get.error);
  });
}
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
let noticeSerial=0;
function notice(message, retry = false) {
  noticeSerial++;delete error.dataset.tone;
  error.replaceChildren(document.createTextNode(message));
  const action = document.createElement("button");
  action.textContent = retry ? copy("Повторить", "Retry") : t("doneAction");
  action.onclick = retry ? save : () => error.replaceChildren();
  error.append(action);
  error.scrollIntoView({ block: "nearest" });
}
function proSuccessNotice(message){
  notice(message);error.dataset.tone="success";
  const serial=noticeSerial;
  setTimeout(()=>{if(serial===noticeSerial){error.replaceChildren();delete error.dataset.tone;}},3000);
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
  const key = workspaceKey;
  const request = db.transaction("day").objectStore("day").get(key);
  request.onsuccess = () => {
    const latest = request.result;
    if (
      key === workspaceKey &&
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
const pendingIDs = new Set();
window.addEventListener("pagehide", () => {
  if (!pendingWrites && !unsaved) return;
  try {
    sessionStorage.setItem(
      recoveryKey(),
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
function interruptedSave(stored,key=workspaceKey,currentRevision=revision) {
  try {
    const raw=sessionStorage.getItem(recoveryKey(key)) || (key==="v1"?sessionStorage.getItem("focuselle:pending"):null);
    if(!raw)return;
    const pending=JSON.parse(raw);
    if(pending.revision===currentRevision || pending.writes.includes(stored?.writeID))return pending.snapshot;
  } catch { /* The database remains authoritative. */ }
}
function clearRecovery(key) {
  try {
    sessionStorage.removeItem(recoveryKey(key));
    if(key==="v1")sessionStorage.removeItem("focuselle:pending");
  }catch{}
}

function save() {
  const generation = epoch;
  const key = workspaceKey;
  const importReceipt = planImportReceipt;
  if (state.cloud && cloudStatus !== "syncing" && !cloudConflict) updateCloudStatus(navigator.onLine ? "idle" : "offline");
  try {
    if (state.cloud) cloud.snapshots(state, catalog.items);
    const snapshot = structuredClone(state);
    snapshot.writeID = crypto.randomUUID();
    const tx = db.transaction("day", "readwrite");
    const store = tx.objectStore("day");
    const read = store.get(key);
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
      store.put(snapshot, key);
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
      clearRecovery(key);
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
      changes?.postMessage({key,revision});
      scheduleCloud();
    };
  } catch {
    failedSave();
  }
}

function cloudLabel() {
  return ({
    guest: copy("Локальный режим", "Guest mode"),
    choice: copy("Выбери данные аккаунта", "Choose account data"),
    loading: copy("Загрузка аккаунта…", "Loading account…"),
    idle: copy("Ожидают синхронизации", "Waiting to sync"),
    syncing: copy("Синхронизация…", "Syncing…"),
    synced: copy("Данные синхронизированы", "Synced"),
    offline: copy("Без сети · изменения сохранены на устройстве", "Offline · changes saved on device"),
    conflict: copy("Нужно разрешить различия", "Review changes"),
    unavailable: copy("Не удалось синхронизировать · повтори позже", "Sync unavailable · retry later"),
    expired: copy("Сессия истекла · войди снова", "Session expired · sign in again"),
  })[cloudStatus] || "";
}
function cloudUI() {
  const status = escapeHTML(cloudLabel());
  const name = cloudSession ? escapeHTML(cloudSession.name) : copy("Войти в Focuselle", "Sign in to Focuselle");
  const initials = cloudSession ? escapeHTML(cloudSession.name.trim().split(/\s+/).slice(0,2).map(v=>v[0]).join("").toUpperCase()) : icon("person");
  return button("account", '<span class="account-avatar">'+initials+'</span><span class="grow"><b>'+name+' <span data-pro-badge>'+ (proVerified()?proUI.badge():"")+'</span></b><small data-cloud-status>'+status+'</small></span>'+icon("arrow"),"more-row");
}
function updateCloudStatus(value) {
  cloudStatus=value;
  for(const el of document.querySelectorAll("[data-cloud-status]"))el.textContent=cloudLabel();
}
function accountActivity() {
  if(workspaceKey==="v1")return "";
  const records=state.cloud?.focusRecords||[];
  const active=new Set(records.filter(r=>r.kind==="visit"&&r.payload).map(r=>r.id));
  const booked=new Set(state.history.filter(e=>e.elapsed>0).map(e=>dateKey(new Date(entryDay(e)))));
  const progress=new Map();
  for(const r of records.filter(r=>r.kind==="goalDay"&&r.payload)){
    const g=JSON.parse(r.payload);if(!g.day||!(g.targetSeconds>0))continue;
    const v=progress.get(g.day)||{target:0,actual:0};
    v.target+=g.targetSeconds;v.actual+=Math.min(g.targetSeconds,g.seconds||0);progress.set(g.day,v);
  }
  const keys=recentDays(364).map(d=>dateKey(new Date(d)));
  const cells=keys.map(k=>{const v=progress.get(k),ratio=v?Math.min(1,v.actual/v.target):0;
    const level=ratio>0?Math.max(2,Math.ceil(ratio*4)):active.has(k)||booked.has(k)?1:0;
    return '<i data-level="'+level+'" title="'+escapeHTML(k+' · '+(v?Math.round(ratio*100)+'%':level?copy("Есть активность","Activity recorded"):copy("Нет записей","No records")))+'"></i>';}).join("");
  const activeCount=keys.filter(k=>active.has(k)||booked.has(k)||progress.has(k)).length;
  return '<section class="account-activity"><div class="account-activity-head"><h3>'+copy("Активность","Activity")+'</h3><small>'+copy("Последние 12 месяцев","Last 12 months")+'</small></div><div class="account-activity-total"><strong>'+activeCount+'</strong><span>'+copy("Дней с записями","Days with records")+'</span></div><div tabindex="0" class="account-calendar-scroll" aria-label="'+copy("Активность за последние 52 недели","Activity over the last 52 weeks")+'"><div class="account-heatmap">'+cells+'</div></div><div class="account-calendar-legend"><span>'+copy("Нет записей","No records")+'</span><span><i data-level="0"></i><i data-level="1"></i><i data-level="2"></i><i data-level="3"></i><i data-level="4"></i></span><span>'+copy("Цели выполнены","Goals met")+'</span></div></section>';
}
function accountDialog() {
  if (!cloudSession) return show('<h2>'+copy("Вход в Focuselle","Sign in to Focuselle")+'</h2><div class="auth-intro"><img class="auth-mark" src="icon192.png" alt=""><p>'+copy("Твой план, цели и история на всех устройствах.","Your plan, goals and history across devices.")+'</p></div>'+button("accountTelegram",'<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M3 11.4 21 4l-4 17-6-5-3 3 1-6 9-6-11 6z"/></svg>'+copy("Продолжить через Telegram","Continue with Telegram"),"primary auth-telegram")+'<div class="auth-divider"><span>'+copy("или по почте","or with email")+'</span></div><form id="accountEmail" class="stack"><label>'+copy("Почта","Email")+'<input name="email" type="email" required autocomplete="email" placeholder="name@example.com"></label><label>'+copy("Пароль","Password")+'<input name="password" type="password" required autocomplete="current-password" placeholder="••••••••"></label><button class="quiet auth-email-button">'+copy("Войти по почте","Sign in with email")+'</button></form>',"account-profile");
  const initials=escapeHTML(cloudSession.name.trim().split(/\s+/).slice(0,2).map(v=>v[0]).join("").toUpperCase());
  const provider=cloudSession.provider?.startsWith("custom:telegram")?"Telegram":cloudSession.provider==="email"?copy("Почта","Email"):copy("Аккаунт Focuselle","Focuselle account");
  let html='<h2>'+copy("Профиль","Profile")+'</h2><div class="account-profile"><div class="account-identity"><span class="account-avatar">'+initials+'</span><div><b>'+escapeHTML(cloudSession.name)+'</b><small>'+provider+'</small></div><span data-pro-badge>'+(proVerified()?proUI.badge():"")+'</span></div></div><div class="profile-sync"><span class="profile-sync-icon">'+icon("refresh")+'</span><div class="grow"><b>'+copy("Синхронизация аккаунта","Account sync")+'</b><small data-cloud-status role="status">'+escapeHTML(cloudLabel())+'</small></div>'+(workspaceKey!=="v1"?button("accountSync",copy("Обновить","Sync now"),"primary"):"")+'</div>'+proUI.proCard(locale,proStatus(),true);
  if (workspaceKey==="v1") html+='<p>'+copy("На аккаунт не попадут локальные данные без разрешения.", "Guest data stays on this device unless you choose to copy it.")+'</p>'+button("accountOpen",copy("Открыть данные аккаунта", "Open account data"),"primary")+button("accountCopy",copy("Скопировать местные данные в аккаунт", "Copy device data into account"),"quiet");
  else {
    html+=button("accountLocalMode",copy("Открыть гостевые данные отдельно", "Open guest data separately"),"quiet");
    if (cloudConflict) {
      const current=cloud.snapshots(state,catalog.items);
      const label=r=>{if(!r?.payload)return copy("Удалено","Deleted");const v=JSON.parse(r.payload);const name=v.title||v.item?.name||v.name||r.kind;
        if(r.kind==="plan")return name+" · "+v.day+" "+(v.startMinute==null?copy("без времени","unscheduled"):String(Math.floor(v.startMinute/60)).padStart(2,"0")+":"+String(v.startMinute%60).padStart(2,"0"));
        if(r.kind==="goal")return name+" · "+v.targetMinutes+" "+t("minute");return name;};
      const list=["day","focus"].flatMap(k=>[...cloudConflict[k].conflicts].map(id=>'<li><b>'+escapeHTML(label(current[k].get(id)))+'</b> · '+escapeHTML(label(cloudConflict[k].remote.get(id)))+'</li>')).join("");
      html+='<p>'+copy("Изменения одной записи на двух устройствах отличаются. Остальные записи сохраняются.", "The same record has different changes on both devices. Other records will be kept.")+'</p><ul class="account-tasks">'+list+'</ul>'+button("accountKeepLocal",copy("Сохранить изменения телефона", "Keep phone changes"))+button("accountKeepRemote",copy("Выбрать изменения аккаунта", "Use account changes"));
    }
    const overlaps=state.plans.some(p=>p.time&&!p.done&&state.plans.some(q=>q.id!==p.id&&q.time&&!q.done&&p.date===q.date&&clashes(p,[q])));
    if(overlaps) html+='<p role="status">'+copy("На двух устройствах добавлены пересекающиеся занятия. Оба сохранены; выбери время в планировщике.","Activities from both devices overlap. Both are saved; adjust their times in Planner.")+'</p>';
    if(state.cloud?.focusRecords?.some(r=>r.kind==="task"&&r.payload)) {
      const tasks=state.cloud.focusRecords.filter(r=>r.kind==="task"&&r.payload).map(r=>JSON.parse(r.payload));
      html+='<h3>'+copy("Задачи из приложения Mac", "Tasks from Mac")+'</h3><ul class="account-tasks">'+tasks.map(t=>'<li>'+escapeHTML(t.title)+' · '+escapeHTML(t.plannedDay)+'</li>').join("")+'</ul>';
    }
  }
  html+=accountActivity()+'<div class="profile-account-section"><h3>'+copy("Аккаунт","Account")+'</h3>'+button("accountLogout",copy("Выйти", "Sign out"),"profile-account-row")+'</div>';
  if(cloudSession.registeredAt)html+='<p class="profile-member">'+copy("В Focuselle с","Member since")+' '+escapeHTML(new Date(cloudSession.registeredAt).toLocaleDateString(locale,{day:"numeric",month:"long",year:"numeric"}))+'</p>';
  show(html,"account-profile");
  const calendar=dialog.querySelector(".account-calendar-scroll");if(calendar)calendar.scrollLeft=calendar.scrollWidth;
}
async function waitForWrites() {
  const end=Date.now()+5000;
  while(pendingWrites && Date.now()<end) await new Promise(r=>setTimeout(r,30));
  return !pendingWrites && !unsaved;
}
async function switchWorkspace(target, importGuest=false, leaving=false) {
  if((busy()&&!leaving) || !await waitForWrites()) throw Error("Finish active activity or save first");
  const oldKey=workspaceKey, old=structuredClone(state), oldRevision=revision, oldEpoch=epoch;
  const stored=await loadWorkspace(target);
  if (workspaceKey!==oldKey || revision!==oldRevision || epoch!==oldEpoch || (busy()&&!leaving) || pendingWrites || unsaved) throw Error("Workspace changed");
  const pending=interruptedSave(stored,target,stored?.revision||0);
  const recovered=pending&&(target==="v1"?!pending.cloud:!!pending.cloud)?pending:null;
  let next={...structuredClone(defaultState),...stored,...recovered};
  if(stored&&!stored.nativeAppearance&&!recovered?.nativeAppearance)next.appearance="classic";
  next.revision=stored?.revision||0;
  if (target!=="v1") {
    next.cloud??={focusBase:[],dayBase:[],focusRecords:[],assignments:[]};
    if(importGuest) {
      // Copy record identities, never transfer timer, settings, credentials,
      // or silently overwrite an earlier account copy.
      const source=structuredClone(old);
      const local=cloud.snapshots(source,catalog.items), targetRows=cloud.snapshots(next,catalog.items);
      const merged={};
      for (const kind of ["day","focus"]) {
        merged[kind]=new Map(targetRows[kind]);
        for (const [k,r] of local[kind]) {
          const other=merged[kind].get(k);
          if (other && cloud.payload(JSON.parse(other.payload))!==cloud.payload(JSON.parse(r.payload))) throw Error("Existing account record differs; open account without copying");
          merged[kind].set(k,r);
        }
      }
      next=cloud.applySnapshots(next,merged.day,merged.focus,catalog.items);
      // Stable IDs must also survive a later import from this guest copy.
      state=source;
      save();
      if(!await waitForWrites()) throw Error("Unable to save guest data");
    }
  } else delete next.cloud;
  cloudGeneration++; clearTimeout(cloudScheduled); cloudConflict=null;
  proPlanDraft=null;proTemplateDraft=null;proScreen="";
  workspaceKey=target; epoch++; revision=next.revision||0;
  state=next; unsaved=false; selection=null; focusDraft=null; draft=null;
  selectedDay=today(); page=morePage; showCatalog=false;
  if(dialog.open) dialog.close(); if(prefs.open) prefs.close(); if(choices.open) choices.close();
  render();
  if(target!=="v1") { save(); updateCloudStatus(navigator.onLine?"idle":"offline"); scheduleCloud(0); }
  else {if(recovered)save();updateCloudStatus(cloudSession?"choice":"guest");}
}
async function enterAccount(v) {
  if(busy() || !await waitForWrites()) throw Error("Finish active timer before signing in");
  if (cloudSession && cloudSession.id!==v.id && workspaceKey!=="v1") await switchWorkspace("v1");
  if(cloudSession?.id!==v.id) resetPro();
  cloudSession=v; cloud.storeSession(v);
  void refreshPro();
  if(sessionStorage.getItem(enabledKey(v.id))==="1") await switchWorkspace(accountKey(v.id));
  else { updateCloudStatus("choice"); render(); accountDialog(); }
}
function scheduleCloud(delay=500) {
  if(!cloudSession || workspaceKey==="v1" || cloudConflict) return;
  clearTimeout(cloudScheduled);
  cloudScheduled=setTimeout(runCloud,delay);
}
async function runCloud() {
  if(cloudRunning || !cloudSession || workspaceKey==="v1" || cloudConflict) return;
  if(!navigator.onLine) {updateCloudStatus("offline");return;}
  // Don't replace a running timer, open form, or unsaved IndexedDB write.
  if(busy()||pendingWrites||unsaved||dialog.open||prefs.open||choices.open) {scheduleCloud(3000);return;}
  const expected=cloudGeneration, scope=workspaceKey;
  const active=()=>cloudGeneration===expected&&scope===workspaceKey&&cloudSession&&scope===accountKey(cloudSession.id);
  let retry=false;
  cloudRunning=true;updateCloudStatus("syncing");
  try {
    const v=await cloud.validSession(cloudSession);
    if(!active())return;
    cloudSession=v; cloud.storeSession(v);
    if(!proEntitlement||performance.now()-proLastChecked>60000)void refreshPro();
    const sent=cloud.snapshots(state,catalog.items);
    const bases={day:cloud.rows(state.cloud.dayBase,cloud.dayKinds,true),focus:cloud.rows(state.cloud.focusBase,cloud.focusKinds,true)};
    const mutations={day:cloud.mutations(sent.day,bases.day),focus:cloud.mutations(sent.focus,bases.focus)};
    const answer=await cloud.exchangeWorkspace(v,mutations.focus,mutations.day);
    if(!active())return;
    if(busy()||pendingWrites||unsaved||dialog.open||prefs.open||choices.open){retry=true;updateCloudStatus("idle");return;}
    const current=cloud.snapshots(state,catalog.items);
    const result={
      day:cloud.reconcile(sent.day,current.day,bases.day,answer.day,mutations.day,cloud.dayKinds),
      focus:cloud.reconcile(sent.focus,current.focus,bases.focus,answer.focus,mutations.focus,cloud.focusKinds),
    };
    if(result.day.conflicts.size||result.focus.conflicts.size) {
      cloudConflict=result;updateCloudStatus("conflict");return;
    }
    const next=cloud.applySnapshots(state,result.day.desired,result.focus.desired,catalog.items);
    next.cloud.dayBase=[...result.day.remote.values()];next.cloud.focusBase=[...result.focus.remote.values()];
    const after=cloud.snapshots(next,catalog.items);
    retry=cloud.mutations(after.day,result.day.remote).length>0||cloud.mutations(after.focus,result.focus.remote).length>0;
    if(cloud.payload(next)!==cloud.payload(state)) {
      state=next;save();await waitForWrites();
      if(!active())return;
      if(unsaved){updateCloudStatus("unavailable");return;}
      render();
    }
    updateCloudStatus(retry?"idle":"synced");
  } catch(e) {
    if(active()) {
      if([401,403].includes(e.status)) {
        updateCloudStatus("expired");
        if(!busy()&&await waitForWrites()&&active()){
          await switchWorkspace("v1",false,true);
          cloudSession=null;resetPro();cloud.storeSession(null);updateCloudStatus("guest");render();
          notice(copy("Сессия истекла. Войди снова, данные аккаунта сохранены.", "Session expired. Sign in again; account data is saved."));
        }
      } else updateCloudStatus(navigator.onLine?"unavailable":"offline");
    }
  } finally {cloudRunning=false;if(retry&&active())scheduleCloud(600);else if(!active()&&cloudSession&&workspaceKey!=="v1")scheduleCloud(0);}
}
async function resolveCloud(keepLocal) {
  if(!cloudConflict||workspaceKey==="v1"||busy()||!await waitForWrites()) return;
  const conflict=cloudConflict,current=cloud.snapshots(state,catalog.items),chosen={};
  for(const [kind,kinds] of [["day",cloud.dayKinds],["focus",cloud.focusKinds]]) {
    const base=cloud.rows(state.cloud[kind+"Base"],kinds,true),r=conflict[kind];
    chosen[kind]=cloud.resolve(current[kind],base,r.remote,r.conflicts,keepLocal);
  }
  const next=cloud.applySnapshots(state,chosen.day,chosen.focus,catalog.items);
  next.cloud.dayBase=[...conflict.day.remote.values()];next.cloud.focusBase=[...conflict.focus.remote.values()];
  state=next;cloudConflict=null;save();render();updateCloudStatus("idle");scheduleCloud(0);
}
async function handleAccountAction(action) {
  try {
    if(action==="account") {accountDialog();return;}
    if(action==="accountTelegram") {
      if(busy()||!await waitForWrites())throw Error("Finish the activity first");
      await cloud.telegramLogin();return;
    }
    if(action==="accountOpen"||action==="accountCopy") {
      if(!cloudSession)return;
      await switchWorkspace(accountKey(cloudSession.id),action==="accountCopy");
      sessionStorage.setItem(enabledKey(cloudSession.id),"1"); return;
    }
    if(action==="accountLocalMode"){
      if(!cloudSession)return;
      await switchWorkspace("v1");sessionStorage.removeItem(enabledKey(cloudSession.id));updateCloudStatus("choice");accountDialog();return;
    }
    if(action==="accountSync"){if(dialog.open)dialog.close();updateCloudStatus(navigator.onLine?"idle":"offline");scheduleCloud(0);return;}
    if(action==="accountKeepLocal"||action==="accountKeepRemote"){if(dialog.open)dialog.close();await resolveCloud(action==="accountKeepLocal");return;}
    if(action==="accountLogout") {
      if(!cloudSession)return;
      const old=cloudSession;
      if(workspaceKey!=="v1"){
        let paused=false;
        if(state.timer?.until){state.timer.remaining=left();state.timer.until=null;paused=true;}
        if(state.active?.watch&&!state.active.pausedAt){state.active.pausedAt=Date.now();paused=true;}
        if(paused)save();
        await switchWorkspace("v1",false,true);
      }
      cloudSession=null;resetPro();cloudGeneration++;cloudConflict=null;updateCloudStatus("guest");render();
      await cloud.logout(old);return;
    }
  } catch {notice(copy("Не удалось выполнить действие. Заверши текущий таймер, сохрани изменения или повтори вход.", "Couldn’t complete this action. Finish the timer, save your changes or sign in again."));}
}
function proVerified(){return !!cloudSession&&isProEntitled(proEntitlement,cloudSession.id);}
function hasPro(){return proVerified()&&workspaceKey===accountKey(cloudSession.id)&&!!state.cloud;}
function proStatus(){
  if(!cloudSession)return "guest";
  if(proVerified())return "active";
  if(proLoading)return "loading";
  if(proError||proEntitlement?.status==="active")return "unavailable";
  return proEntitlement?.status||"loading";
}
function resetPro(){proRefreshGeneration++;proEntitlement=null;proLoading=false;proError=false;proLastChecked=0;proPlanDraft=null;proTemplateDraft=null;}
function refreshProPresentation(){
  for(const el of document.querySelectorAll("[data-pro-status]"))el.textContent=proUI.statusText(locale,proStatus());
  for(const el of document.querySelectorAll("[data-pro-badge]"))el.innerHTML=proVerified()?proUI.badge():"";
  // A revoked/expired entitlement cannot leave an interactive premium editor open.
  if(proScreen&&proScreen!=="home"&&!hasPro()&&dialog.open){showProHome();return;}
  if(proScreen==="home"&&dialog.open){showProHome();return;}
  if(!dialog.open&&!prefs.open&&!choices.open&&!document.activeElement?.matches("input,select,textarea"))render();
}
async function refreshPro(){
  if(!cloudSession||!navigator.onLine||proLoading)return;
  const account=cloudSession.id, serial=++proRefreshGeneration;
  proLoading=true;proError=false;
  try {
    const current=cloudSession;
    const v=await fetchProEntitlement(current);
    if(serial!==proRefreshGeneration||cloudSession?.id!==account)return;
    proEntitlement=v;proLastChecked=performance.now();
  }catch{
    if(serial!==proRefreshGeneration||cloudSession?.id!==account)return;
    proEntitlement=null;proError=true;proLastChecked=performance.now();
  }finally{
    if(serial===proRefreshGeneration&&cloudSession?.id===account){proLoading=false;refreshProPresentation();}
  }
}
function showProHome(){
  proScreen="home";
  show(proUI.proHomeHTML(locale,proStatus(),{signedIn:!!cloudSession,workspace:hasPro(),expiry:proEntitlement?.expiresAt}),"pro-modal");
  if(cloudSession&&!proEntitlement&&!proLoading&&!proError&&navigator.onLine)void refreshPro();
}
function needPro(){
  if(!hasPro()){showProHome();return false;}
  return true;
}
const proClock=n=>String(Math.floor(n/60)).padStart(2,"0")+":"+String(n%60).padStart(2,"0");
const proMinute=time=>Number(time.slice(0,2))*60+Number(time.slice(3,5));
function proDateFromKey(key){return day(new Date(key+"T12:00:00"));}
const proGoalAssignments=()=>Object.fromEntries((state.cloud?.assignments||[]).map(a=>[a.id,a.goalID]));
const proDateDelta=(a,b)=>Math.round((Date.parse(a+"T12:00:00Z")-Date.parse(b+"T12:00:00Z"))/86400000);
function plannerInput(mode,date,budget,energy){
  const dateISO=dateKey(date), now=new Date();
  if(dateISO<dateKey(today()))throw Error("Past day");
  const endMinute=Math.min(1440,Math.max(1,state.endHour*60+(state.endMinute||0)));
  const current=date===today()?Math.min(endMinute,Math.ceil((now.getHours()*60+now.getMinutes())/5)*5):Math.min(endMinute,9*60);
  const dayLimit=Math.min(endMinute,state.endHour*60+(state.endMinute||0));
  const assignments=proGoalAssignments();
  // Progress is derived only from real records. Goal rate depends on the
  // Monday-starting week; completion and existing scheduled blocks are distinct.
  const anchor=new Date(dateISO+"T12:00:00"), weekday=(anchor.getDay()+6)%7;
  const dailyReport=analyticsForPWA(state,{endingAt:anchor,days:1,titleForItem:i=>i?.name||t(i?.id)});
  const weeklyReport=analyticsForPWA(state,{endingAt:anchor,days:Math.min(7,weekday+1),titleForItem:i=>i?.name||t(i?.id)});
  const goals=state.goals.filter(g=>g.cloudID).map(g=>{
    const preference=(state.proGoalPreferences||[]).find(p=>p.id===g.cloudID)||{};
    const weekly=g.cloudPeriod==="week";
    const report=weekly?weeklyReport:dailyReport;
    const record=report.goals.find(r=>r.id===g.cloudID);
    return {id:g.cloudID,title:g.cloudTitle||g.item.name||t(g.item.id),targetMinutes:g.target,completedMinutes:Math.max(0,Math.round(record?.actualMinutes||0)),daysRemaining:weekly?7-weekday:1,priority:preference.priority||2,deadlineDays:preference.deadlineDay?proDateDelta(preference.deadlineDay,dateISO):undefined};
  });
  const fixed=[],candidates=[],sources=new Map();
  const historyRate=id=>{
    const cutoff=new Date(dateISO+"T12:00:00");cutoff.setDate(cutoff.getDate()-28);
    const lower=dateKey(cutoff),rows=state.plans.filter(p=>p.item.id===id&&dateKey(p.date)>=lower&&dateKey(p.date)<dateISO);
    return rows.length>=3?Math.round(100*rows.filter(p=>p.done).length/rows.length):undefined;
  };
  const dayPlans=onDay(date);
  for(const plan of dayPlans){
    const goalID=assignments[plan.item.id]||state.goals.find(g=>g.item.id===plan.item.id)?.cloudID;
    const start=plan.time?proMinute(plan.time):null;
    const end=start==null?null:Math.min(1440,start+plan.item.minutes);
    const past=mode==="adapt"&&!plan.done&&start!==null&&end<=current;
    if(start!==null&&end>start&&!past){
      fixed.push({id:plan.id,startMinute:start,endMinute:end,goalID,status:plan.done?"completed":runningPlan()===plan.id?"running":"pending"});
      continue;
    }
    if(plan.done||runningPlan()===plan.id)continue;
    const id="0-plan-"+plan.id;
    candidates.push({id,title:plan.item.name||t(plan.item.id),minutes:Math.min(1440,plan.item.minutes),goalID,energy:plan.item.energy,completionRate:historyRate(plan.item.id),splittable:false});
    sources.set(id,{planID:plan.id,item:plan.item,goalID});
  }
  for(const goal of goals){
    if(goal.completedMinutes>=goal.targetMinutes)continue;
    const g=state.goals.find(v=>v.cloudID===goal.id);
    const linked=(g.cloudLinks||[]).map(id=>all().find(i=>i.id===id)).find(Boolean);
    let item=linked||all().find(i=>i.id===g.item.id);
    if(!item||g.item.id==="focusTitle")item={id:"pro-goal-"+goal.id,name:goal.title,category:"work",energy:1,resource:"none",minutes:50};
    const id="1-goal-"+goal.id;
    candidates.push({id,title:goal.title,goalID:goal.id,minutes:Math.min(1440,Math.max(5,goal.targetMinutes-goal.completedMinutes)),energy:item.energy,completionRate:historyRate(item.id),splittable:true});
    sources.set(id,{item,goalID:goal.id});
  }
  // Active timer/activities aren't movable. The preview is disabled while any
  // device-local interval is running and stale input is checked again on apply.
  const input={nowMinute:current,endMinute:Math.max(current,dayLimit),budgetMinutes:Math.max(0,Math.min(1440,budget)),fixed,goals,candidates,energy:energy===""?undefined:Number(energy),breakMinutes:10,focusBlockMinutes:50};
  return {input,sources,goals};
}
function showProPlanner(mode,date=selectedDay,budget=Math.min(120,Math.max(5,state.window||120)),energy=""){
  if(!needPro())return;
  if(busy()){notice(copy("Сначала заверши активный таймер или занятие.","Finish the active timer or activity first."));return;}
  if(dateKey(date)<dateKey(today()))date=today();
  const built=plannerInput(mode,date,budget,energy);
  const proposal=makeProPlan(built.input);
  proPlanDraft={mode,date,budget,energy,proposal};
  proScreen=mode;
  show(proUI.plannerHTML(locale,proposal,{date:dateText(date),budget,energy,mode,goals:built.goals,preferences:state.proGoalPreferences||[]}),"pro-modal");
}
function saveProGoalPreferences(form){
  const data=new FormData(form),existing=new Map((state.proGoalPreferences||[]).map(p=>[p.id,p]));
  for(const goal of state.goals.filter(g=>g.cloudID)){
    const p=data.get("priority:"+goal.cloudID), deadline=data.get("deadline:"+goal.cloudID);
    if(p===null)continue;
    const priority=Number(p);
    if(![1,2,3].includes(priority))throw Error("Invalid priority");
    if(deadline&&!/^\d{4}-\d{2}-\d{2}$/.test(deadline))throw Error("Invalid date");
    existing.set(goal.cloudID,{id:goal.cloudID,priority,...(deadline?{deadlineDay:deadline}:{})});
  }
  state.proGoalPreferences=[...existing.values()];
  save();
}
function applyProPlan(){
  if(!needPro()||busy()||!proPlanDraft||pendingWrites||unsaved)return;
  const d=proPlanDraft,built=plannerInput(d.mode,d.date,d.budget,d.energy);
  if(!isProPlanFresh(d.proposal,built.input)){
    showProPlanner(d.mode,d.date,d.budget,d.energy);
    dialog.querySelector(".pro-sheet")?.insertAdjacentHTML("afterbegin",'<p class="pro-review-notice" role="status">'+copy("Расписание изменилось. Проверь новый вариант.","The schedule changed. Review the new proposal.")+'</p>');return;
  }
  if(d.proposal.errors?.length)throw Error("Invalid proposal");
  const next=structuredClone(state.plans),own=structuredClone(state.own),links=new Map((state.cloud.assignments||[]).map(a=>[a.id,a.goalID]));
  let added=0;
  const changedIDs=new Set();
  // Build the complete proposal locally before changing persisted state.
  for(const block of d.proposal.blocks){
    const duration=block.endMinute-block.startMinute,time=proClock(block.startMinute);
    if(block.kind==="break"){
      const item={id:"pro-rest-"+duration,name:copy("Перерыв","Break"),category:"rest",resource:"none",energy:0,minutes:duration};
      const plan={id:crypto.randomUUID(),date:d.date,item,time};
      if(clashes(plan,next))throw Error("Overlap");
      next.push(plan);if(![...own,...catalog.items].some(x=>x.id===item.id))own.push(item);added++;continue;
    }
    const source=built.sources.get(block.candidateID);
    if(!source)throw Error("Unknown candidate");
    if(source.planID){
      if(changedIDs.has(source.planID))throw Error("Existing plan split");
      const i=next.findIndex(p=>p.id===source.planID);
      if(i<0||next[i].done||next[i].item.minutes!==duration)throw Error("Plan changed");
      const plan={...next[i],time};
      if(clashes(plan,next))throw Error("Overlap");
      next[i]=plan;changedIDs.add(source.planID);added++;
    }else{
      const item={...source.item,minutes:duration},plan={id:crypto.randomUUID(),item,date:d.date,time};
      if(clashes(plan,next))throw Error("Overlap");
      if(source.goalID){
        if(links.has(item.id)&&links.get(item.id)!==source.goalID)throw Error("Goal association changed");
        links.set(item.id,source.goalID);
      }
      if(![...own,...catalog.items].some(x=>x.id===item.id))own.push(source.item);
      next.push(plan);added++;
    }
  }
  if(!added)return;
  state.plans=next;state.own=own;state.cloud.assignments=[...links].map(([id,goalID])=>({id,goalID}));
  selectedDay=d.date;page=1;showCatalog=false;proPlanDraft=null;proScreen="";
  if(dialog.open)dialog.close();save();render(true);
  proSuccessNotice(copy("План применён. Остальные занятия не изменены.","Plan applied. Other activities remain unchanged."));
}
function showProReport(){
 if(!needPro())return;
 proScreen="report";
 show(proUI.analyticsHTML(locale,analyticsForPWA(state,{endingAt:new Date(),days:7,titleForItem:i=>i?.name||t(i?.id)})),"pro-modal");
}
function showProTemplates(){
 if(!needPro())return;
 proScreen="templates";proTemplateDraft=null;
 show(proUI.templateListHTML(locale,state.proTemplates||[]),"pro-modal");
}
function templateInput(template,startDay,weeks){
 return {template,startDay,weeks,plans:state.plans,activePlanID:runningPlan(),goalAssignments:proGoalAssignments(),goalIDs:state.goals.map(g=>g.cloudID).filter(Boolean),endMinute:Math.min(1440,state.endHour*60+(state.endMinute||0))};
}
function showTemplatePreview(id,startDay=dateKey(selectedDay),weeks=1){
 if(!needPro())return;
 const template=(state.proTemplates||[]).find(t=>t.id===id);if(!template)throw Error("Template missing");
 if(startDay<dateKey(today()))startDay=dateKey(today());
 const input=templateInput(template,startDay,weeks),preview=previewTemplate(input);
 proTemplateDraft={id,startDay,weeks,preview};proScreen="template-preview";
 const rows=preview.additions.map(p=>'<div class="pro-metric-row"><span>'+escapeHTML(p.day)+' · '+(p.startMinute==null?copy("без времени","unscheduled"):proClock(p.startMinute))+'</span><b>'+title(p.item)+'</b></div>').join("");
 show('<div class="pro-sheet"><span class="pro-kicker">'+proUI.badge()+'</span><h2>'+escapeHTML(template.name)+'</h2><form id="pro-template-refresh" class="pro-plan-controls"><label>'+copy("Первая дата","First date")+'<input type="date" required name="startDay" min="'+dateKey(today())+'" value="'+escapeHTML(startDay)+'"></label><label>'+copy("Недель повторения","Weeks to repeat")+'<input type="number" name="weeks" required min="1" max="12" value="'+weeks+'"></label><button class="primary">'+copy("Показать план","Preview plan")+'</button></form><p>'+copy("Будет добавлено","Will add")+' '+preview.additions.length+' · '+copy("Пропущено из-за совпадений","Skipped collisions")+' '+preview.skipped.length+'</p>'+rows+(preview.assignmentConflicts.length?'<p class="pro-footnote">'+copy("Некоторые связи с целями уже отличаются. Они не будут перезаписаны.","Some existing goal links differ and will not be overwritten.")+'</p>':"")+(preview.additions.length?button("proTemplateApply",copy("Добавить занятия","Add activities"),"primary"):"")+button("proFeature:templates",copy("Назад","Back"),"quiet")+'</div>',"pro-modal");
}
function applyProTemplate(){
 if(!needPro()||busy()||pendingWrites||unsaved||!proTemplateDraft)return;
 const d=proTemplateDraft,template=(state.proTemplates||[]).find(t=>t.id===d.id);
 if(!template)return;
 const input=templateInput(template,d.startDay,d.weeks);
 if(!isTemplatePreviewFresh(d.preview,input)){showTemplatePreview(d.id,d.startDay,d.weeks);notice(copy("План изменился. Проверь новый вариант.","Schedule changed. Review the new preview."));return;}
 const next=structuredClone(state.plans),own=structuredClone(state.own),links=new Map((state.cloud.assignments||[]).map(a=>[a.id,a.goalID]));
 for(const a of d.preview.additions){
   const p={id:a.id,item:a.item,date:proDateFromKey(a.day),time:a.startMinute==null?"":proClock(a.startMinute)};
   if(next.some(v=>v.id===p.id)||clashes(p,next))throw Error("Template collision");
   next.push(p);if(![...own,...catalog.items].some(x=>x.id===a.item.id))own.push(a.item);
 }
 for(const a of d.preview.assignments)if(!links.has(a.itemID)||links.get(a.itemID)===a.goalID)links.set(a.itemID,a.goalID);
 state.plans=next;state.own=own;state.cloud.assignments=[...links].map(([id,goalID])=>({id,goalID}));
 selectedDay=proDateFromKey(d.startDay);page=1;showCatalog=false;proScreen="";proTemplateDraft=null;
 if(dialog.open)dialog.close();save();render(true);
}
async function handleProForm(form){
 try{
  if(!needPro())return;
  const data=new FormData(form);
  if(form.id==="pro-plan-controls"){
    const old=proPlanDraft;if(!old)return;
    const budget=Number(data.get("budget")),energy=String(data.get("energy")||"");
    if(!Number.isInteger(budget)||budget<5||budget>1440||!["","0","1","2"].includes(energy))throw Error("Invalid plan");
    saveProGoalPreferences(form);if(!await waitForWrites())throw Error("Unable to save");
    if(hasPro())showProPlanner(old.mode,old.date,budget,energy);
  } else if(form.id==="pro-template-create"){
    if(busy()||!await waitForWrites())return;
    const template=captureTemplate({id:crypto.randomUUID(),name:String(data.get("name")||""),day:selectedDay,plans:state.plans,activePlanID:runningPlan(),goalAssignments:proGoalAssignments()});
    state.proTemplates=[...(state.proTemplates||[]),template];save();showProTemplates();
  } else if(form.id==="pro-template-refresh"){
    const d=proTemplateDraft;if(d)showTemplatePreview(d.id,String(data.get("startDay")),Number(data.get("weeks")));
  }
 }catch{notice(copy("Не удалось подготовить предложение. Проверь данные и попробуй снова.","Could not prepare the proposal. Check your data and try again."));}
}
async function handleProAction(action){
 try{
  const [key,id]=action.split(":");
  if(key==="proHome"){showProHome();return;}
  if(key==="proAccount"){proScreen="";accountDialog();return;}
  if(key==="proRefresh"){await refreshPro();showProHome();return;}
  if(!needPro())return;
  if(key==="proFeature"){
    if(id==="plan"||id==="adapt")showProPlanner(id,page===1?selectedDay:today());
    else if(id==="report")showProReport();
    else if(id==="templates"){if(page!==1)selectedDay=today();showProTemplates();}
    else if(id==="protect"){proScreen="protect";show(proUI.protectionHTML(locale),"pro-modal");}
  }else if(key==="proApplyPlan"){if(await waitForWrites())applyProPlan();}
  else if(key==="proTemplatePreview")showTemplatePreview(id);
  else if(key==="proTemplateDelete"){
    const t=(state.proTemplates||[]).find(v=>v.id===id);if(!t)return;
    proScreen="templates";show('<h2>'+escapeHTML(t.name)+'</h2><p>'+copy("Удалится только шаблон. Уже добавленные занятия останутся.","Only the template is removed. Existing activities remain.")+'</p>'+button("proTemplateConfirmDelete:"+id,copy("Удалить шаблон","Delete template"),"destructive")+button("proFeature:templates",copy("Отмена","Cancel")),"pro-modal");
  }else if(key==="proTemplateConfirmDelete"){state.proTemplates=(state.proTemplates||[]).filter(t=>t.id!==id);save();showProTemplates();}
  else if(key==="proTemplateApply"){if(await waitForWrites())applyProTemplate();}
 }catch{notice(copy("Предложение не применено. Данные не изменены.","Proposal was not applied. Your data is unchanged."));}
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
      { transform: `translateY(${replacing ? 8 : 26}px)`, opacity: 1 },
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
    transform: (from.transform === "none" ? "" : from.transform + " ") + "translateY(105%)",
    opacity: 1,
  }], { duration: 180, easing: "cubic-bezier(.38,0,.65,1)" }, () => sheet.close());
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
                  (e) => entryDay(e) === today() && e.item.id === item.id,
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

function calendarDays(start,end){
  const first=new Date(start+"T12:00:00"),last=new Date(end+"T12:00:00"),days=[];
  if(!Number.isFinite(+first)||!Number.isFinite(+last)||dateKey(first)!==start||dateKey(last)!==end||first>last)return [];
  for(let d=new Date(first);d<=last;d.setDate(d.getDate()+1)){if(days.length>=3660)return [];days.push(day(d));}
  return days;
}
const reportDays=()=>reportCustom?calendarDays(reportCustom.start,reportCustom.end):recentDays(range);
function chooseReportPeriod(n){
  range=n;
  reportCustom=n===56?{start:dateKey(recentDays(n)[0]),end:dateKey(today())}:null;
  progressDate=reportDays().at(-1)||today();
}
function reportPeriodName(n){return n===1?copy("Сегодня","Today"):n===7?copy("7 дней","7 days"):copy("30 дней","30 days");}
function reportDateLabel(d){return new Date(d).toLocaleDateString(locale,{day:"numeric",month:"short",year:"numeric"});}
function reportRangeTitle(days){return days.length===1?reportDateLabel(days[0]):reportDateLabel(days[0])+" – "+reportDateLabel(days.at(-1));}
function progressPeriodControl(days){
  const oneCustom=reportCustom&&days.length===1;
  const label=oneCustom?reportRangeTitle(days):reportCustom?copy("Выбрать","Choose"):reportPeriodName(range);
  return '<div class="report-period-control"><button type="button" class="report-period-menu" data-action="reportPeriod" aria-haspopup="dialog" aria-label="'+escapeHTML(copy("Период","Period")+" · "+label)+'"><span>'+escapeHTML(label)+'</span><svg aria-hidden="true" viewBox="0 0 24 24"><path d="m7 9 5-5 5 5M7 15l5 5 5-5"/></svg></button>'+
   (oneCustom?button("rangeToday",copy("Сегодня","Today"),"report-period-today"):'<span class="report-period-dates">'+escapeHTML(reportRangeTitle(days))+'</span>')+'</div>';
}
function openReportPeriod(){
  return show('<h2>'+copy("Период","Period")+'</h2><div class="report-period-options">'+[1,7,30].map(n=>button("range:"+n,'<span>'+reportPeriodName(n)+'</span>'+(!reportCustom&&range===n?icon("tick"):""),"report-period-option")).join("")+button("rangeCustom",'<span>'+copy("Выбрать","Choose")+'</span>'+(reportCustom?icon("tick"):icon("arrow")),"report-period-option")+'</div>',"report-period");
}
function openReportCustom(){
  const days=reportDays();
  return show('<h2>'+copy("Выбрать период","Choose period")+'</h2><form id="report-custom-form" class="stack"><div class="report-date-group"><label><span>'+copy("С","From")+'</span>'+nativeField("start","date",dateKey(days[0]),true)+'</label><label><span>'+copy("По","To")+'</span>'+nativeField("end","date",dateKey(days.at(-1)),true)+'</label></div><p class="report-range-error" role="alert" hidden></p><button class="primary" type="submit">'+copy("Применить","Apply")+'</button></form>',"report-custom");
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
  button(action, icon("plus") + '<span class="add-action-label">'+label+'</span>', "workspace-action").replace("<button",'<button aria-label="'+escapeHTML(label)+'"');
const iconButton = (action, name, label, style = "round") =>
  button(action, icon(name), style).replace(
    "<button",
    '<button aria-label="' + label + '"',
  );
const sum = (values) => values.reduce((a, b) => a + b, 0);
const percentDisplay = n => `<span class="percent-display">${n}<span class="percent-unit">%</span></span>`;
function change(value, previous, description) {
  if (!previous || !value) return "";
  const percent = Math.round(((value - previous) * 100) / previous);
  if (!percent || Math.abs(percent) > 999) return "";
  return `<span class="delta ${percent > 0 ? "gain" : ""}" title="${description}"><span class="sr">${description} </span>${percentDisplay((percent > 0 ? "+" : "−")+Math.abs(percent))}</span>`;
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
function overview(trends = false, portion = "all") {
  const dates = recentDays(56);
  const totals = new Map(
    dates.map((date) => [
      date,
      { focus: 0, activity: 0, count: 0, logged: false },
    ]),
  );
  for (const e of state.history) {
    const bucket = totals.get(entryDay(e));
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
 ${portion==="history"?"": `<div class="metrics">
 ${stat("flame", now.count, t("library"), "report:activity", yesterday.count)}
 ${stat("layers", Math.floor(now.focus / minute), copy("Фокус, мин", "Focus, min"), "report:focus", Math.floor(yesterday.focus / minute))}
 ${stat("spark", Math.floor(daily.at(-1) / minute), copy("Всего, мин", "Total, min"), "report:all", Math.floor(daily.at(-2) / minute))}
 </div>`}
 ${portion==="metrics"?"":`<div class="month">
 <button data-action="report:30">${copy("Последние 30 дней", "Last 30 days")}<span>${daysActive} / 30 ${icon("arrow")}</span></button>
 <div class="cells">${month.map((v, i) => `<button data-action="detailDay:${i}" aria-label="${dateText(dates[i + 26])} · ${timeText(v.focus + v.activity)}" class="${v.activity + v.focus ? "filled" : v.logged ? "logged" : ""}"></button>`).join("")}</div><output hidden></output></div>`}
</div>`;
}

// The same activity record can count toward a goal and a habit without
// creating another time entry. Manual habit checks never contribute minutes.
function goals(count = 1, compact = false, days = recentDays(count)) {
  const todayOnly=count===1&&days[0]===today();
  const totals = new Map();
  for (const entry of state.history) {
    if (!days.includes(entryDay(entry))) continue;
    if (entry.activity && entry.focus)
      totals.set(
        entry.item.id,
        (totals.get(entry.item.id) || 0) + entry.elapsed,
      );
    const id = entry.focus ? "focusTitle" : entry.item.id;
    totals.set(id, (totals.get(id) || 0) + entry.elapsed);
  }
  const scores=[];
  const rows = state.goals
    .map(({ item, target, cloudID, cloudLinks, cloudPeriod }) => {
      const actual = cloudID ? state.history.filter(e=>days.includes(entryDay(e))&&(e.goalID===cloudID||cloudLinks?.includes(e.item.id)||(item.id==="focusTitle"&&e.focus))).reduce((n,e)=>n+e.elapsed,0) : (totals.get(item.id) || 0);
      const limit = target * count / (cloudPeriod==="week"?7:1);
      scores.push(Math.min(1,Math.max(0,actual/(limit*minute))));
      return button(
        "goal:" + item.id,
        `<span>${title(item)}${icon("arrow")}</span>
 <span><strong>${timeText(actual)}</strong><small>${copy("из", "of")} ${timeText(limit * minute)}</small></span>
 <span class="meter"><i style="width:${Math.min(100, (100 * actual) / (limit * minute))}%"></i></span>`,
        "goal",
      );
    })
    .join("");
  const ratio=scores.length?Math.round(100*sum(scores)/scores.length):0;
  if(compact&&scores.length>1)return '<section class="goals goal-overview">'+button("sectionGoals",
    '<span class="goal-overview-head"><span class="goal-overview-title grow" role="heading" aria-level="2">'+t("desktopDailyGoals")+'</span><strong class="goal-score">'+percentDisplay(ratio)+'</strong>'+icon("arrow")+'</span><span class="meter"><i style="width:'+ratio+'%"></i></span><div><span>'+copy("Целей выполнено","Goals completed")+'</span><span>'+scores.filter(v=>v===1).length+'/'+scores.length+'</span></div>',"goal-summary")+'</section>';
  return `<section class="goals"><div class="row"><h2 class="grow">${t(todayOnly ? "desktopDailyGoals" : "progressGoals") }</h2>${count===1&&scores.length?`<strong class="goal-score">${percentDisplay(ratio)}</strong>`:""}${addAction("newGoal", t("addTaskWeb"))}</div>${count===1&&scores.length?`<button class="goal-summary" data-action="sectionGoals" aria-label="${copy("Открыть прогресс целей","Open goal progress")}"><span class="meter"><i style="width:${ratio}%"></i></span><div><span>${copy("Целей выполнено","Goals completed")}</span><span>${scores.filter(v=>v===1).length}/${scores.length}</span></div></button>`:""}${rows ? (compact&&scores.length>1?"":rows) : "<p>" + copy("Выбери занятие и задай дневную норму.", "Choose an activity and set a daily target.") + "</p>"}</section>`;
}
function minutesField(name, label, value, min, max=1440) {
  return `<div class="minutes-field"><label for="minutes-${name}">${label}</label>
  <div class="stepper">
  <button type="button" data-step="-5" aria-label="${copy("Уменьшить на 5 минут", "Decrease by 5 minutes")}">${icon("minus")}</button>
  <input id="minutes-${name}" name="${name}" type="number" inputmode="numeric" min="${min}" max="${max}" value="${value}" required>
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
 ${minutesField("target", (goal?.cloudPeriod==="week"?copy("Минут в неделю","Minutes per week"):copy("Минут в день", "Minutes per day")), goal?.target || 30, 1, goal?.cloudPeriod==="week"?10080:1440)}</div>
 <button class="primary">${t("saveItem")}</button></form>
 ${goal ? button("removeGoal:" + id, copy("Убрать цель", "Remove goal")) : ""}`);
}
function habits() {
  const days=recentDays(7);
  const records=state.habits.map(({item,checks})=>{
    const automatic=new Set(state.history.filter(e=>(!e.focus||e.finished)&&e.item.id===item.id).map(e=>entryDay(e)));
    return {item,checks,automatic,marked:checks.includes(today())||automatic.has(today())};
  });
  return '<section class="habits"><div class="row"><h2 class="grow">'+t("desktopHabits")+(records.length?' <small class="habit-counter">'+records.filter(v=>v.marked).length+'/'+records.length+'</small>':"")+'</h2>'+iconButton("newHabit","plus",t("desktopHabitAdd"))+'</div>'+
    (records.length?records.map(({item,checks,automatic,marked})=>`<div class="row native-habit">
    <button class="round habit-toggle" data-action="checkHabit:${item.id}" aria-label="${t(marked?"desktopHabitUndo":"desktopHabitCheck")} · ${title(item)}" aria-pressed="${marked}" ${automatic.has(today())?"disabled":""}>${icon("tick")}</button>
    <span class="grow">${title(item)}</span><div class="dots">${days.map(date=>`<i title="${dateText(date)}" class="${automatic.has(date)||checks.includes(date)?"filled":""}"></i>`).join("")}</div>
    ${iconButton("habit:"+item.id,"ellipsis",t("desktopHabitRemove"))}</div>`).join(""):'<p>'+copy("Добавь занятие, которое хочешь повторять регулярно.","Choose an activity to repeat regularly.")+'</p>')+'</section>';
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
  <div class="today-lead"><header class="native-page-heading"><h1>${copy("Ещё", "More")}</h1></header>
  <section class="more-utility account-group">${cloudUI()}${proUI.proCard(locale,proStatus())}</section>
  <section class="hero more-hero">
    ${button("go:2",`<span class="more-action-icon">${icon("timer")}</span><span class="more-action-text"><strong>${state.timer?phaseName(phase):t("focusTitle")}</strong><small>${state.timer?timerSummary:cycleText()+" "+t("minute")}</small></span>${state.timer?`<span data-more-remaining class="more-clock">${digits(left())}</span>`:""}${icon("arrow")}`,"more-focus more-focus-row")}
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
function todayGoalRecommendation(free){
  if(!hasPro()||busy()||free<5||!state.goals.some(g=>g.cloudID))return "";
  try{
    const built=plannerInput("plan",today(),Math.min(120,free),"");
    const proposal=makeProPlan(built.input);
    const block=proposal.blocks.find(b=>b.kind==="activity"&&b.goalID);
    if(!block)return "";
    const g=built.goals.find(x=>x.id===block.goalID);
    if(!g)return "";
    const minutes=block.endMinute-block.startMinute;
    return button("proFeature:plan",'<span class="grow"><small>'+copy("По твоим целям","Toward your goals")+'</small><b>'+escapeHTML(block.title)+' · '+mins(minutes)+'</b></span>'+icon("arrow"),"today-goal-recommendation");
  }catch{return "";}
}
function todayPlanSummary() {
  const plans=onDay(today()), completed=plans.filter(p=>p.done).length;
  const logged=state.history.filter(e=>entryDay(e)===today()).reduce((n,e)=>n+e.elapsed,0);
  if(!plans.length&&!logged)return "";
  return '<div class="today-plan-status">'+
    (plans.length?button("go:1",'<span class="plan-count"><b>'+completed+'/'+plans.length+'</b><span class="plan-count-track"><i style="width:'+Math.round(completed/plans.length*100)+'%"></i></span></span><span>'+t("dayDone")+'</span>',"today-plan-indicator"):"")+
    (logged?button("report:all",'<span>'+copy("Учтено","Logged")+' · '+timeText(logged)+'</span>'+icon("arrow"),"today-logged"):"")+'</div>';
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
              "Выберите занятие",
              "Choose an activity",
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
            ? [t("planNext"), mins(duration)].join(" · ")
            : upcoming
              ? upcoming.time + " · " + title(upcoming.item)
              : copy("Затем перерыв", "Then a break") +
                " · " +
                mins(state.rest);
  const length = planned
    ? `<span>${icon("clock")}${mins(duration)}</span>`
    : icon("clock") + timePicker("duration", "duration", state.duration);

  const chips = discover
    ? `<div class="chips"><div>${icon("clock")}${timePicker("window", "available", free ? available() : state.window)}</div><div>${icon("compass")}${picker("energy", "energy", [0, 1, 2], state.energy, (i) => t(levels[i]))}</div></div>`
    : planned ? "" : `<div class="chips"><div>${length}</div>
  <span>${icon("target")}${open.length ? copy("В плане", "Planned") + " · " + open.length : copy("Нет планов", "No plans")}</span></div>`;
  const now=new Date();
  const date = now.toLocaleDateString(locale,{weekday:"short",day:"numeric",month:"short"})+" · "+now.toLocaleTimeString(locale,{hour:"2-digit",minute:"2-digit"});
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
  return `<div class="split today-layout"><div class="today-lead"><header class="native-page-heading"><div><small>${navigator.onLine ? date : copy("Без сети", "Offline")}</small><h1>${t("todayTitle")}</h1></div><div class="native-heading-actions">${iconButton("logTime","clock",copy("Записать время","Log time"))}${iconButton("addToday","calendar",copy("Добавить в план","Add to plan"))}</div></header><section class="hero${!busy()&&planned&&!current?" planned-hero":""}">
 ${!busy()&&free>0?'<div class="today-free-caption">'+icon("clock")+'<span>'+copy("Свободно до","Free until")+' '+(upcoming?upcoming.time:new Date(endOfDay(today())).toLocaleTimeString(locale,{hour:"2-digit",minute:"2-digit",hourCycle:"h23"}))+'</span></div>'+(planned&&!current?'<div class="today-free-value">'+timeText(free*minute)+' '+copy("свободно","free")+'</div>':""):""}
 <h2 class="hero-title">${busy() ? (state.timer?.phase && state.timer.phase !== "focus" ? phaseName(state.timer.phase) : title(item)) : button("choose", `${planned ? `<span class="today-item-glyph">${icon(item.category)}</span>` : ""}<span class="today-item-title">${discover ? (free ? timeText(free*minute) + " " + copy("свободно", "free") : copy("День завершён", "Day complete")) : item.id === "focusTitle" ? copy("Глубокий фокус", "Deep focus") : title(item)}</span>${icon("arrow")}`, "hero-options")}</h2>
 <div class="topline hero-context"><p>${note || label}</p>${!busy() && planned && free ? "" : discover ? `<span class="tag">${copy("До ", "Until ")}${upcoming && startOf(upcoming) < endOfDay(today()) ? upcoming.time : new Date(endOfDay(today())).toLocaleTimeString(locale, { hour: "2-digit", minute: "2-digit", hourCycle: "h23" })}</span>` : !busy() && !planned ? button("routines", tag, "tag") : `<span class="tag">${tag}</span>`}</div>
 ${busy() ? `<div class="timer" id="${state.timer ? "digits" : "activityTime"}"></div>` : chips}
 ${state.active ? `<div class="activity-controls">${state.active.watch ? iconButton("pauseWatch", state.active.pausedAt ? "play" : "pause", state.active.pausedAt ? copy("Продолжить", "Resume") : t("pauseItem")) : ""}${button("finish", t("finish"), "primary")}</div>` : state.timer ? button("go:2", copy("Открыть таймер", "Open timer"), "primary") : button(action, discover ? (free ? icon("compass") + copy("Подобрать занятие", "Find an activity") : t("desktopPlanner")) : icon("play") + (planned ? t("startItem") : t("focusNow")), "primary")}
 ${!busy()?'<div class="today-secondary-actions">'+button("logTime:today",copy("Записать время","Log time"),"quiet")+button("outside:today",copy("Вне плана","Outside plan"),"quiet")+'</div>':""}
 </section>${todayGoalRecommendation(free)}${todayPlanSummary()}</div>
 <div class="today-plan">${goals(1,true)}${habits()}${planList(today(), true)}</div>
 <div class="today-overview"><h2 class="today-logged-heading">${copy("Учтённое время","Time logged")}</h2>${overview(false,"metrics")}${overview(false,"history")}${overview(true)}</div></div>`;
}
function planList(date, home = false) {
  const plans = onDay(date);
  const { current, free } = agenda();
  const dayEnd=state.endHour*60+(state.endMinute||0), now=new Date();
  let cursor=date===today()?Math.ceil((now.getHours()*60+now.getMinutes())/5)*5:0;
  const canShowGap=!home&&dateKey(date)>=dateKey(today());
  const gap=(start,end)=>canShowGap&&end-start>=5?'<div class="planner-gap"><div><b>'+proClock(start)+' – '+proClock(end)+'</b><small>'+timeText((end-start)*minute)+' '+copy("свободно","free")+'</small></div>'+iconButton("gap:"+start+":"+end,"plus",copy("Заполнить окно","Fill time slot"),"round")+'</div>':"";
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
      let before="";
      if(canShowGap&&p.time&&!p.done){const start=proMinute(p.time);before=gap(cursor,Math.min(start,dayEnd));cursor=Math.max(cursor,Math.min(dayEnd,start+p.item.minutes));}
      else if(canShowGap&&!p.time&&cursor<dayEnd){before=gap(cursor,dayEnd);cursor=dayEnd;}
      const ends=p.time?proClock(Math.min(1440,proMinute(p.time)+p.item.minutes)):"";
      const timeColumn=home?"":'<span class="timeline-time"><b>'+escapeHTML(p.time||"—")+'</b><small>'+escapeHTML(ends||duration)+'</small></span><span class="timeline-glyph">'+icon(p.item.category)+'</span>';
      const details=home?status+" · "+time:(p.done||running||!p.time?status:duration+" · "+status);
      const action=canStart?"start:"+p.id:home||p.done||running?"planItem:"+p.id:"reschedule:"+p.id;
      const actionGlyph=canStart?"play":p.done&&!home?"check":home||running?"arrow":"calendar";
      return `${before}<div class="plan-line ${running || current === p ? "current" : ""}">
 <button data-action="planItem:${p.id}" class="entry">${home ? (p.done ? icon("check") : "<i></i>") : timeColumn}<span class="grow"><strong>${title(p.item)}</strong><small>${details}</small></span></button>
 ${button(action, (home ? duration : "") + (action.startsWith("reschedule:")?'<span class="move-label">'+(p.time?copy("Перенести","Move"):copy("Время","Time"))+'</span>':"") + icon(actionGlyph), "entry-action").replace("<button", `<button aria-label="${escapeHTML((canStart?t("startItem"):action.startsWith("reschedule:")?t("desktopPlannerSetTime"):t("desktopPlanner"))+" · "+title(p.item))}"`)}
 </div>`;
    })
    .join("");
  if (home)
    return `<section class="queue home-queue"><div class="row"><h2 class="grow">${copy("Расписание на сегодня", "Today's schedule")}</h2>${button("go:1", copy("Весь план", "Full plan") + icon("arrow"), "quiet")}</div>${rows || button("planToday", icon("plus") + t("desktopPlannerAdd"), "empty-plan")}</section>`;
  return `<section class="queue">${rows ? `<div class="timeline">${rows}${gap(cursor,dayEnd)}</div>` : `<div class="plan-empty"><small>${dateText(date)}</small><h2>${copy("Свободный день", "An open day")}</h2><p>${copy("На этот день ничего не запланировано.", "Nothing is planned for this day.")}</p>${button("quickAdd", icon("plus") + t("desktopPlannerAdd"), "primary")}</div>`}${button("outside", `<span class="plan-outside-icon">${icon("compass")}</span><span class="grow"><strong>${t("desktopHistorySpontaneous")}</strong><small>${copy("Выбрать занятие без расписания", "Choose an activity without scheduling it")}</small></span>${icon("arrow")}`, "plan-outside", busy())}</section>`;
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
function plannerWeek(date) {
  const around=new Date(date);
  const weekday=around.getDay();
  const offset=locale==="ru"?(weekday+6)%7:weekday;
  return Array.from({length:7},(_,i)=>day(new Date(around).setDate(around.getDate()-offset+i)));
}
function planner() {
  const dates=plannerWeek(selectedDay);
  const scheduled = onDay(selectedDay);
  const planned = sum(scheduled.map((p) => p.item.minutes));
  const dayMinutes=Math.max(1,state.endHour*60+(state.endMinute||0));
  const free = Math.max(0, dayMinutes-planned);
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
  return `<div class="planner-date-heading">${button("plannerCalendar",icon("calendar")+dateText(selectedDay),"planner-date-picker")}<div>${button("date:today",t("todayTitle"),"quiet")}${iconButton("date:prev","back",copy("Предыдущий день","Previous day"))}${iconButton("date:next","arrow",copy("Следующий день","Next day"))}</div></div><section class="calendar-card"><div class="weekstrip" role="group" aria-label="${copy("Дни недели", "Days of the week")}">${days}</div>
 <div class="calendar-summary"><div><small>${copy("Запланировано", "Planned")} · </small><strong>${timeText(planned * minute)}</strong></div><div><small>${copy("В запасе", "Unscheduled")} · </small><b>${timeText(free * minute)}</b></div><span class="planner-day-meter" aria-hidden="true"><i style="width:${Math.min(100,planned/dayMinutes*100)}%"></i></span></div></section>
 ${scheduled.some(p=>!p.done&&clashes(p,scheduled)) ? '<p class="account-overlap" role="status">'+copy("Некоторые занятия пересекаются или выходят за конец дня. Все сохранены; измени время при необходимости.","Some activities overlap or exceed the end of day. All are saved; adjust times if needed.")+'</p>' : ""}
 <h2 class="planner-schedule-heading">${copy("Расписание","Schedule")}</h2>${planList(selectedDay)}<div class="planner-tools"><h2>${copy("Инструменты","Tools")}</h2><section class="pro-tools-group" aria-label="${copy("Инструменты планирования","Planning tools")}">${proUI.proFeatureCard(locale,"plan",hasPro())}${proUI.proFeatureCard(locale,"adapt",hasPro())}${proUI.proFeatureCard(locale,"templates",hasPro())}</section></div>`;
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
    <div class="quick-date">${icon("calendar")}<span>${isToday ? copy("Сегодня", "Today") + " · " : ""}${dateText(entry.date)}</span><small>${entry.slotStart!=null?proClock(entry.slotStart):t("desktopPlannerNoTime")}</small></div>
    <label class="quick-name"><span>${t("name")}</span><input name="name" required maxlength="160" autocomplete="off" placeholder="${copy("Например, почитать", "For example, read a book")}" value="${escapeHTML(entry.name)}"></label>
    <fieldset class="quick-duration"><legend>${t("duration")}</legend>
      <div class="work-lengths">${quickPresets.map((n) => `<label><input type="radio" name="quickPreset" value="${n}" ${n === entry.duration ? "checked" : ""}><span>${mins(n)}</span></label>`).join("")}</div>
      <div class="quick-custom"><button type="button" class="quiet" data-picker="quickDuration" aria-haspopup="dialog" aria-label="${copy("Другая длительность", "Custom duration")} · ${mins(entry.duration)}"><span>${quickPresets.includes(entry.duration) ? copy("Другая длительность", "Custom duration") : mins(entry.duration) + " · " + copy("Изменить", "Edit")}</span>${icon("arrow")}</button><input type="hidden" name="quickDuration" value="${entry.duration}" aria-label="${copy("Длительность занятия", "Activity duration")}"></div>
    </fieldset>
    <button type="submit" class="primary">${copy("Добавить в план", "Add to plan")}</button>
    ${entry.slotStart==null?button("catalog", `${icon("book")}<span>${copy("Выбрать готовое занятие", "Choose an existing activity")}</span>${icon("arrow")}`, "quick-catalog"):""}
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
 <label>${t("desktopPlannerDate")}${nativeField("date","date",iso,true)}</label>
 <label>${t("desktopPlannerStart")}${nativeField("time","time",p.time||"")}</label>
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
 <div class="focus-config-group"><div class="focus-config-task"><span>${copy("Занятие","Activity")}</span>${tasks()}</div>
 <div class="focus-setup-row">${timePicker("duration", "duration", state.duration)}</div>
 ${quickCycles()}</div>
 <h3 class="sheet-label">${copy("Режим", "Mode")}</h3><div class="pref-options">${["focus", "short", "long"].map((k) => `<button class="routine" data-action="phase:${k}" aria-pressed="${state.phase === k}"><span class="grow">${phaseName(k)}</span>${mins(phaseMinutes(k))}${icon("tick")}</button>`).join("")}</div>
 <h3 class="sheet-label">${copy("Циферблат", "Timer face")}</h3>${faceOptions(true)}
 ${button("cancel", t("doneAction"), "primary")}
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
  const history = state.history.filter((e) => e.focus && entryDay(e) === today());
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
      const date = entryDay(e);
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
    (e) => included.has(entryDay(e)) && (kind === "all" || e.focus),
  );
}
function comparison(records,days) {
  const start=new Date(days[0]);
  const previous=entriesFor(Array.from({length:days.length},(_,i)=>day(new Date(start).setDate(start.getDate()-days.length+i))));
  const count = kind === "activity" && range === 1;
  const measure = (list) =>
    count ? list.length : sum(list.map((e) => e.elapsed));
  const current = measure(records),
    prior = measure(previous);
  if (!current || !prior) return "";
  const period =
    range === 1 && days[0]===today()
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
    state.history.filter((e) => e.elapsed > 0).map((e) => entryDay(e)),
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
document.addEventListener("keydown",event=>{
  const cell=event.target.closest?.(".goal-heat-cell");if(!cell)return;
  const movement={ArrowLeft:-7,ArrowRight:7,ArrowUp:-1,ArrowDown:1}[event.key];if(movement==null)return;
  event.preventDefault();const cells=[...cell.parentElement.querySelectorAll("button")];const next=cells[cells.indexOf(cell)+movement];if(next&&!next.disabled){next.click();}
});
function goalProgressSection(period,selectedDays){
  const end=Date.now(), lastWeek=plannerWeek(today()), last=new Date(lastWeek.at(-1)), days=Array.from({length:91},(_,i)=>day(new Date(last).setDate(last.getDate()-90+i))), keys=days.map(d=>dateKey(new Date(d)));
  const grouped=new Map();
  const add=(key,target,actual)=>{if(!(target>0))return;const scores=grouped.get(key)||[];scores.push(Math.max(0,Math.min(1,actual/target)));grouped.set(key,scores);};
  for(const r of (state.cloud?.focusRecords||[]).filter(r=>r.kind==="goalDay"&&r.payload)){
    const v=JSON.parse(r.payload);if(v.day&&v.day<dateKey(end))add(v.day,v.targetSeconds,v.seconds||0);
  }
  for(const g of state.goals){
    const actual=state.history.filter(e=>entryDay(e)===today()&&(g.cloudID?e.goalID===g.cloudID||g.cloudLinks?.includes(e.item.id)||(g.item.id==="focusTitle"&&e.focus):(g.item.id==="focusTitle"?e.focus:e.item.id===g.item.id))).reduce((sum,e)=>sum+e.elapsed,0);
    add(dateKey(end),g.target*minute/(g.cloudPeriod==="week"?7:1),actual);
  }
  const ratios=new Map([...grouped].map(([k,v])=>[k,sum(v)/v.length]));
  const rangeKeys=selectedDays.map(d=>dateKey(new Date(d))), measured=rangeKeys.filter(k=>ratios.has(k)), mean=measured.length?Math.round(100*sum(measured.map(k=>ratios.get(k)))/measured.length):null;
  const todayKey=dateKey(end), selectedKey=selectedDays.length===1?dateKey(selectedDays[0]):null;
  const activeKey=selectedKey&&keys.includes(selectedKey)&&selectedKey<=todayKey?selectedKey:null;
  const describe=k=>dateText(new Date(k+"T12:00:00"))+" · "+(ratios.has(k)?Math.round(ratios.get(k)*100)+"%":copy("Нет данных","No data"));
  const cells=keys.map(k=>{const ratio=ratios.get(k),future=k>todayKey,level=future?"future":ratio===undefined?0:ratio===0?1:ratio===1?5:Math.min(4,Math.ceil(ratio*3)+1),label=future?copy("Будущий день","Future day"):describe(k);return '<button type="button" class="goal-heat-cell" data-goal-day="'+k+'" data-day-label="'+escapeHTML(label)+'" aria-label="'+escapeHTML(label)+'" aria-pressed="'+(k===activeKey)+'" tabindex="'+(k===(activeKey||todayKey)?0:-1)+'" '+(future?"disabled":"")+'><i data-level="'+level+'"></i></button>';}).join("");
  const weekLabels=days.slice(0,7).map(d=>'<span>'+new Date(d).toLocaleDateString(locale,{weekday:"short"}).replace(".","")+'</span>').join("");
  return '<section class="native-goal-report"><small>'+copy("Среднее за период","Average for period")+'</small><strong>'+(mean===null?"—":percentDisplay(mean))+'</strong><div class="goal-report-detail"><span>'+copy("Дней с планом целей","Days with recorded goal plan")+'</span><b>'+measured.length+'/'+rangeKeys.length+'</b></div><div class="goal-report-detail"><span>'+copy("План выполнен","Goal plan completed")+'</span><b>'+measured.filter(k=>ratios.get(k)===1).length+'</b></div><div class="goal-report-calendar-head"><b>'+copy("13 недель","13 weeks")+'</b><span>'+dateText(days[0])+' – '+dateText(today())+'</span></div><div class="goal-calendar-layout"><div class="goal-calendar-weekdays" aria-hidden="true">'+weekLabels+'</div><div class="native-goal-heatmap" role="group" aria-label="'+copy('Цели по дням','Goals by day')+'">'+cells+'</div></div><output class="goal-day-readout" aria-live="polite">'+escapeHTML(activeKey?describe(activeKey):copy("Выбери день на календаре","Choose a day on the calendar"))+'</output><div class="account-calendar-legend goal-calendar-legend"><span>'+copy("Нет данных","No data")+'</span><span><i data-level="0"></i><i data-level="1"></i><i data-level="2"></i><i data-level="3"></i><i data-level="4"></i><i data-level="5"></i></span><span>100%</span></div>'+(mean===null?'<p>'+copy("Пока нет истории дневных целей. Записи появляются по мере выполнения плана.","No recorded goal plans yet. Records appear as you work on goals.")+'</p>':"")+'</section>'+goals(period,false,selectedDays);
}
function progress() {
  const days = reportDays();
  const records = entriesFor(days);
  const total = (list) => list.reduce((sum, e) => sum + e.elapsed, 0);
  const byDay = new Map(days.map((date) => [date, []]));
  for (const entry of records) byDay.get(entryDay(entry))?.push(entry);
  const values = days.map((date) => total(byDay.get(date)));
  progressChart = { days, values, byDay };
  if (!byDay.has(progressDate)) progressDate = days.at(-1);
  const selected = days.indexOf(progressDate);
  const selectedLabel = progressDayLabel(progressDate, values[selected]);
  const max = Math.max(1, ...values);
  const periodControl=progressPeriodControl(days);
  const sectionNav='<div class="progress-section-nav" role="group" aria-label="'+copy("Раздел статистики","Progress section")+'">'+button("sectionGoals",copy("Цели","Goals"),progressMode==="goals"?"selected":"")+button("sectionTime",copy("Учтённое время","Time logged"),progressMode==="time"?"selected":"")+'</div>';
  if(progressMode==="goals")return sectionNav+periodControl+goalProgressSection(range,days)+proUI.proFeatureCard(locale,"report",hasPro());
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

  return `${sectionNav}${periodControl}${proUI.proFeatureCard(locale,"report",hasPro())}<section class="report">
 ${picker("kind", "category", ["all", "activity", "focus"], kind, (k) => t({ all: "all", activity: "library", focus: "focusTitle" }[k]))}
 <div class="report-total"><small>${copy("Учтённое время", "Time logged")}</small><h2>${timeText(logged)}</h2></div>
 ${comparison(records,days)}
 ${logged ? "" : `<div class="report-empty"><p>${copy("За этот период записей нет.", "No entries for this period.")}</p>${kind === "activity" ? button("go:1", t("desktopPlanner"), "primary") : state.timer ? "" : button("actions", copy("Быстрые действия", "Quick actions"), "primary")}</div>`}
 <div class="chart ${range === 7 ? "week-chart" : range>56?"long-chart":""}" ${range === 1 || !logged ? "hidden" : ""}>${values.map((v, i) => `<div role="img" data-minutes="${v ? Math.floor(v / minute) : ""}" aria-label="${progressDayLabel(days[i], v)}" style="--level:${(v / max) * 100}%" class="${v ? "recorded" : ""}${i === selected ? " inspected" : ""}"></div>`).join("")}
 <input type="range" min="0" max="${days.length - 1}" value="${selected}" aria-label="${copy("Время по дням", "Time by day")}" aria-valuetext="${selectedLabel}" aria-controls="progress-day-detail" name="inspectDay"></div>
 ${range === 7 && logged ? `<div class="week-legend" aria-hidden="true">${days.map((d) => `<span>${new Date(d).toLocaleDateString(locale, { weekday: "short" })}</span>`).join("")}</div>` : ""}
 <div class="actions" ${!logged || range === 1 ? "hidden" : ""}><small class="grow">${dateText(days[0])}</small><small>${days.at(-1)===today()?t("todayTitle"):dateText(days.at(-1))}</small></div>
 ${range === 30 && kind === "all" && records.length ? `<small>${copy("Дней с учтённым временем", "Days with time logged")} · ${values.filter(Boolean).length} / 30</small>` : ""}
 ${logged ? `<section class="day-detail" id="progress-day-detail"><h3>${copy("Время по занятиям", "Time by activity")}</h3>
 <output class="day-readout">${selectedLabel}</output>
 <div class="day-detail-rows">${activityBreakdown(byDay.get(progressDate), values[selected])}</div></section>` : ""}
 </section>${breakdown}
 <div class="milestones"><section><small>${copy("Выполнение плана", "Plan completion")}</small><strong>${plans.length ? percentDisplay(Math.round((plans.filter((p) => p.done).length / plans.length) * 100)) : "—"}</strong></section><section><small>${copy("Средняя сессия", "Average session")}</small><strong>${sessions.length ? timeText(total(sessions) / sessions.length) : "—"}</strong></section></div>
 ${kind === "all" && state.history.some((entry) => entry.elapsed > 0) ? overview(true) : ""}${kind === "all" ? goals(range,false,days) : ""}`;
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
function nativeFieldText(type,value){
  if(!value)return copy("Не задано","Not set");
  if(type==="time")return value.slice(0,5);
  return new Date(value+"T12:00:00").toLocaleDateString(locale,{day:"numeric",month:"short",year:"numeric"});
}
function nativeField(name,type,value,required=false,min=""){
  return '<span class="native-date-field"><span class="native-date-value" aria-hidden="true">'+escapeHTML(nativeFieldText(type,value))+'</span><input name="'+name+'" type="'+type+'" value="'+escapeHTML(value)+'" '+(required?"required":"")+(min?' min="'+escapeHTML(min)+'"':"")+'></span>';
}
document.addEventListener("input",event=>{
  const input=event.target;
  if(input.matches?.(".native-date-field input")){
    const label=input.previousElementSibling;
    if(label)label.textContent=nativeFieldText(input.type,input.value);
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
  return `<header class="settings-header"><h2 id="prefs-heading" tabindex="-1" autofocus>${t("preferences")}</h2>${iconButton("return","x",copy("Закрыть настройки","Close settings"))}</header><div class="preferences">
 <section class="settings-section"><h3>${copy("Распорядок дня","Daily routine")}</h3>
 <div class="settings-group day-times"><label><span>${t("desktopDayEnd")}</span>${nativeField("dayEnd","time",end,true)}</label>
 ${timePicker("window", copy("Свободное время", "Free time"), state.window)}</div></section>
 <section class="settings-section"><h3>${copy("Фокус","Focus")}</h3>
 <div class="settings-group focus-preferences">
 <div class="setting-block"><h4>${copy("Стиль таймера", "Timer style")}</h4>${faceOptions(true)}</div>
 <div class="setting-block"><h4>${copy("Основной интервал работы", "Focus duration")}</h4><div class="work-lengths">${[25,45,50,90].map(n=>`<button data-action="workLength:${n}" aria-pressed="${state.duration===n}" ${state.timer?"disabled":""}>${mins(n)}</button>`).join("")}</div></div>
 ${button("routines", '<span class="grow">' + copy("Фокус и перерыв", "Focus and break") + "</span>" + cycleText() + icon("arrow"), "choose-routine", !!state.timer)}
 <label class="pref-toggle"><span>${copy("Автопереход", "Auto-advance")}<small>${copy("Чередовать фокус и перерывы", "Alternate focus and breaks")}</small></span><input type="checkbox" role="switch" name="autoAdvance" ${state.autoAdvance ? "checked" : ""}></label>
 <label class="pref-toggle"><span>${copy("Звуки таймера", "Timer sounds")}<small>${copy("Звук перехода между интервалами", "Sound when the interval changes")}</small></span><input type="checkbox" role="switch" name="sound" ${state.sound ? "checked" : ""}></label>
 </div></section>
 <section class="settings-section"><h3>${copy("Персонализация","Personalization")}</h3><div class="settings-group personal-links">${options}</div>
 ${state.hidden.length?button("restore",icon("refresh")+t("resetHidden"),"quiet"):""}</section>
 <section class="settings-section"><h3>${copy("Оформление", "Appearance")}</h3><div class="settings-group look">
 <div class="setting-block"><div class="skins" role="group" aria-label="${copy("Тема", "Theme")}">${["systemMode","lightMode","darkMode"].map(mode=>`<button data-action="theme:${mode}" aria-pressed="${state.theme===mode}"><span class="sample ${mode}" aria-hidden="true"><i></i><i></i>${dayWave}<b></b></span>${mode==="systemMode"?copy("Авто","Auto"):t(mode)}</button>`).join("")}</div></div>
 <label class="pref-toggle"><span>${copy("Цветные акценты","Color accents")}<small>${state.appearance==="classic"?copy("Монохромный Focuselle","Monochrome Focuselle"):copy("В календаре и статистике","Calendar and stats")}</small></span><input type="checkbox" role="switch" name="accent" ${state.appearance==="ios"?"checked":""}></label></div></section>
 <section class="settings-section"><h3>${copy("Язык","Language")}</h3><div class="settings-group setting-block">${segments("language",copy("Язык","Language"),["auto","ru","en"],k=>k==="auto"?copy("Авто","Auto"):k==="ru"?"Русский":"English")}</div></section>
 <section class="settings-section"><h3>${copy("План на Mac и телефоне","Plan on Mac and phone")}</h3><div class="settings-group setting-block"><p>${t("planScope")}</p><div class="transfer">${button("importPlan",t("planImport"))}${button("exportPlan",t("planExport"))}</div><input hidden type="file" name="planFile" accept=".json,application/json"><p id="transfer-status" role="status"></p><button hidden type="button" data-action="retryPlanImport">${copy("Повторить сохранение","Retry saving")}</button></div></section>
 <footer>${button("checkUpdate",icon("refresh")+copy("Проверить обновления","Check for updates"),"quiet")}<p id="update" role="status" ${updateAvailable?"":"hidden"}>${updateMessage()}</p><p id="version-note" role="status"></p></footer>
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
  if(sheet==="account-profile"){
    heading.before(head);head.append(heading);head.insertAdjacentHTML("beforeend",iconButton("cancel","x",copy("Закрыть","Close"),"round profile-close"));heading.id="dialog-title";heading.tabIndex=-1;dialog.setAttribute("aria-labelledby",heading.id);present(dialog);dialog.scrollTop=0;heading.focus({preventScroll:true});return;
  }
  if(sheet==="pro-modal"){
    head.innerHTML=grip("cancel");
    head.append(heading);head.insertAdjacentHTML("beforeend",iconButton("cancel","x",copy("Закрыть","Close"),"round pro-close"));
    dialog.querySelector(".stack").prepend(head);
    heading.id="dialog-title";heading.tabIndex=-1;dialog.setAttribute("aria-labelledby",heading.id);
    present(dialog);dialog.scrollTop=0;heading.focus({preventScroll:true});return;
  }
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
        plan.completedAt = Date.now()/1000;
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
      const glyph = slot === 3 ? icon("more") : slot===0 ? icon("sun") :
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
  const attributes = ["data-action", "data-picker", "data-goal-day", "name", "value"].filter(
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
    document.documentElement.classList.contains("dark") ? "#000000" : "#f3f3f3";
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
      ? t("desktopPlanner")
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
  const eyebrow = "";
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
    p.completedAt = Date.now()/1000;
    p.actual = Math.floor(entry.elapsed / minute);
  }
  state.history.push(entry);
}
function newPlan(item) {
  return { id: crypto.randomUUID(), date: selectedDay, item, time: "" };
}
let draft;
document.addEventListener("click", (event) => {
  const cell=event.target.closest?.(".goal-heat-cell");
  if(cell&&!cell.disabled){
    const k=cell.dataset.goalDay;
    if(k===dateKey(today()))chooseReportPeriod(1);
    else if(calendarDays(k,k).length===1){reportCustom={start:k,end:k};range=1;progressDate=day(new Date(k+"T12:00:00"));}
    render(false);
    if(event.detail===0)document.querySelector('.goal-heat-cell[data-goal-day="'+k+'"]')?.focus({preventScroll:true});
    return;
  }
  if (choices.contains(event.target)) return;
  const pickerButton = event.target.closest("[data-picker]");
  if (pickerButton) return openChoices(pickerButton, event.detail === 0);
  const actionControl = event.target.closest("[data-action]");
  const action = actionControl?.dataset.action;
  if (!action) return;
  if (action.startsWith("pro")) {event.preventDefault();void handleProAction(action);return;}
  if (action.startsWith("account")) { event.preventDefault(); void handleAccountAction(action); return; }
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
    case "newHabit": {
      const items=all().filter(i=>!state.habits.some(h=>h.item.id===i.id));
      return show("<h2>"+t("desktopHabitAdd")+"</h2>"+(items.length?items.map(i=>button("habit:"+i.id,'<span class="grow">'+title(i)+'</span>'+icon("plus"),"habit-choice")).join(""):"<p>"+copy("Все занятия уже добавлены.","All activities are already added.")+"</p>"));
    }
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
      state.habits.push({ item, checks: (state.cloud?.orphanChecks||[]).filter(c=>c.itemID===item.id).map(c=>day(new Date(c.day+"T12:00:00"))) });
      break;
    case "confirm-removeGoal": {
      const goal=state.goals.find(g=>g.item.id===id);
      if(state.cloud&&goal?.cloudID)state.cloud.assignments=state.cloud.assignments.filter(a=>a.goalID!==goal.cloudID);
      state.goals = state.goals.filter((g) => g.item.id !== id);
      break;
    }
    case "confirm-habit": {
      const habit=state.habits.find(h=>h.item.id===id);
      if(state.cloud&&habit){const keys=habit.checks.map(v=>{const d=dateKey(v);return{id:id+"|"+d,itemID:id,day:d};});state.cloud.orphanChecks=[...(state.cloud.orphanChecks||[]).filter(c=>c.itemID!==id),...keys];}
      state.habits = state.habits.filter((h) => h.item.id !== id);
      break;
    }
    case "checkHabit": {
      const habit = state.habits.find((h) => h.item.id === id);
      habit.checks = habit.checks.includes(today())
        ? habit.checks.filter((d) => d !== today())
        : [...habit.checks, today()];
      break;
    }
    case "choose":
      return choose();
    case "plannerCalendar":
      return show('<h2>'+copy("Выбрать дату","Choose date")+'</h2><form class="stack" id="planner-date-form"><label class="planner-date-choice"><span>'+copy("Дата","Date")+'</span>'+nativeField("date","date",dateKey(selectedDay),true)+'</label><button type="submit" class="primary">'+copy("Перейти к дате","Go to date")+'</button></form>',"planner-calendar");
    case "date":
      selectedDay =
        id === "today" ? today() : id==="prev" || id==="next"
          ? day(new Date(selectedDay).setDate(new Date(selectedDay).getDate()+(id==="prev"?-1:1)))
          : (plannerWeek(selectedDay)[Number(id)] || selectedDay);
      break;
    case "gap": {
      const start=Number(id),end=Number(refID);if(!Number.isInteger(start)||!Number.isInteger(end)||end-start<5)return;
      const items=all().filter(i=>i.minutes<=end-start&&!state.hidden.includes(i.id));
      return show('<h2>'+copy("Заполнить свободное окно","Fill available time")+'</h2><p>'+proClock(start)+' – '+proClock(end)+'</p>'+button("gapNew:"+start+":"+end,copy("Новое занятие","New activity"),"primary")+items.map(i=>button("gapItem:"+i.id+":"+start,'<span class="grow">'+title(i)+'</span><small>'+mins(i.minutes)+'</small>'+icon("arrow"),"habit-choice")).join(""));
    }
    case "gapItem": {
      if(!item)return;const start=Number(refID);if(!Number.isInteger(start)||start<0||start>=1440)return;
      const flexible=onDay(selectedDay).find(p=>!p.done&&!p.time&&p.item.id===item.id);
      draft=flexible?null:{...newPlan(item),time:proClock(start)};
      return schedule(flexible?{...flexible,time:proClock(start)}:draft);
    }
    case "gapNew": {
      const start=Number(id),end=Number(refID);if(!Number.isInteger(start)||!Number.isInteger(end)||end-start<5)return;
      return quickAdd({origin:page,date:selectedDay,name:"",duration:Math.min(45,end-start),slotStart:start,slotEnd:end});
    }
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
    case "reschedule":
    case "schedule":
      if(!p)return;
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
    case "sectionGoals":
    case "sectionTime":
      progressMode=key==="sectionGoals"?"goals":"time";
      if(page!==3&&progressMode==="goals")chooseReportPeriod(1);
      page=3;
      break;
    case "report":
      progressMode="time";
      progressDate = today();
      chooseReportPeriod(Number(id) || 1);
      kind =
        id === "56" ? "focus" : ["activity", "focus"].includes(id) ? id : "all";
      page = 3;
      break;
    case "reportPeriod":
      return openReportPeriod();
    case "rangeCustom":
      return openReportCustom();
    case "rangeToday":
      chooseReportPeriod(1);
      break;
    case "range":
      if([1,7,30,56].includes(Number(id)))chooseReportPeriod(Number(id));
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
  if (event.target.id.startsWith("pro-")) {event.preventDefault();void handleProForm(event.target);return;}
  if (event.target.id === "accountEmail") {
    event.preventDefault();
    const form=event.target, data=new FormData(form), submit=form.querySelector("button");
    submit.disabled=true;
    void cloud.emailLogin(data.get("email"),data.get("password")).then(enterAccount).catch(()=>{
      notice(copy("Не удалось войти. Проверь почту и пароль.", "Sign-in failed. Check your email and password."));
      submit.disabled=false;
    });
    return;
  }
  event.preventDefault();
  const form = event.target;
  if (form.closest("dialog.leaving")) return;
  const data = Object.fromEntries(new FormData(form));
  const p = state.plans.find((p) => p.id === form.dataset.id);
  if(form.id==="report-custom-form"){
    const days=calendarDays(data.start,data.end), error=form.querySelector(".report-range-error");
    if(!days.length){error.hidden=false;error.textContent=data.end<data.start?copy("Дата окончания должна быть не раньше начала.","The end date must not precede the start."):copy("Выбери период до 10 лет.","Choose a period of up to 10 years.");return;}
    reportCustom={start:data.start,end:data.end};range=days.length;progressDate=days.at(-1);dismiss(dialog);render(true);return;
  }
  if(form.id==="planner-date-form"){
    if(!/^\d{4}-\d{2}-\d{2}$/.test(data.date))return;
    const target=new Date(data.date+"T12:00:00");
    if(!Number.isFinite(+target)||dateKey(target)!==data.date)return;
    selectedDay=day(target);dismiss(dialog);render(true);return;
  }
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
    const planned={...newPlan(item),date:quickAddDraft?.date||selectedDay};
    if(quickAddDraft?.slotStart!=null){
      planned.time=proClock(quickAddDraft.slotStart);
      if(quickAddDraft.slotStart+item.minutes>quickAddDraft.slotEnd||clashes(planned,state.plans)){notice(copy("Занятие не помещается в выбранное окно.","Activity does not fit the selected slot."));return;}
    }
    form.querySelector('[type="submit"]').disabled = true;
    state.own.unshift(item);
    state.plans.push(planned);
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
        cloudTitle: (data.activity === "focusTitle" ? t("focusTitle") : (all().find(i=>i.id===data.activity)?.name || t(data.activity))),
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
      state.habits.push({ item: next.item, checks: (state.cloud?.orphanChecks||[]).filter(c=>c.itemID===next.item.id).map(c=>day(new Date(c.day+"T12:00:00"))) });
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
  if(stored&&!stored.nativeAppearance&&!recovered?.nativeAppearance){state.appearance="classic";state.nativeAppearance=1;save();}
  render();
  setInterval(tick, 1000);
  if (changes) changes.onmessage = event => {if(!event.data?.key || event.data.key===workspaceKey) sync();};
  for (const sheet of [choices, dialog, prefs])
    sheet.addEventListener("close", () => {if(sheet===dialog){proScreen="";proPlanDraft=null;proTemplateDraft=null;}sync();scheduleCloud();});
  window.addEventListener("pageshow", () => {
    sync();
    tick();
    scheduleCloud();
  });
  document.addEventListener("visibilitychange", () => {
    if (!document.hidden) {
      sync();
      tick();
      scheduleCloud();
      void refreshPro();
    }
  });
  for (const event of ["online", "offline"])
    window.addEventListener(event, () => {
      if (!choices.open) render();
      if(event==="online") {scheduleCloud(0);void refreshPro();} else if(cloudSession && workspaceKey!=="v1") updateCloudStatus("offline");
    });
  media.addEventListener("change", () => render());
  try {
    const received=await cloud.consumeCallback();
    const cached=received||cloud.readSession();
    if(cached){
      let v=cached;
      if(navigator.onLine) v=await cloud.validSession(cached);
      await enterAccount(v);
    }
  }catch {cloud.storeSession(null);updateCloudStatus("guest");notice(copy("Не удалось завершить вход. Открой аккаунт и попробуй снова.", "Sign-in could not be completed. Open Account and try again."));}
  setInterval(()=>{if(cloudStatus!=="expired")scheduleCloud(0);},20000);
  setInterval(()=>{if(cloudSession&&navigator.onLine&&performance.now()-proLastChecked>=60000)void refreshPro();if(proEntitlement?.status==="active"&&!proVerified())refreshProPresentation();},10000);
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
