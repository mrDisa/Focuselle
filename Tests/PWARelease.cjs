// Standalone release smoke tests. Every scenario runs on a private localhost origin.
const assert = require("node:assert/strict");
const http = require("node:http");
const fs = require("node:fs");
const path = require("node:path");
const { chromium, webkit } = require("playwright");
const root = process.env.PWA_ROOT;
assert(root, "Set PWA_ROOT to the directory printed by scripts/package-pwa.py");
const types = {
  html: "text/html",
  js: "text/javascript",
  css: "text/css",
  webmanifest: "application/manifest+json",
  json: "application/json",
  png: "image/png",
  woff2: "font/woff2",
};
let updated = false;
const server = http.createServer((request, response) => {
  const pathname = request.url.split("?")[0];
  const file = pathname === "/mobile/" ? "index.html" : path.basename(pathname);
  const mime = types[file.split(".").pop()];
  if (
    !pathname.startsWith("/mobile/") ||
    !mime ||
    !fs.existsSync(path.join(root, file))
  )
    return response.writeHead(404).end();
  let content = fs.readFileSync(path.join(root, file));
  if (updated && file === "sw.js")
    content = content
      .toString()
      .replace(
        /const build = "[a-f0-9]+"/,
        'const build = "next-release-test"',
      );
  if (updated && file === "index.html")
    content = content.toString().replace("<body>", '<body data-build="next">');
  response.writeHead(200, {
    "Content-Type": mime,
    "Cache-Control": "no-cache",
  });
  response.end(content);
});
const engine = process.argv.includes("--webkit") ? "webkit" : "chrome";
const errors = [];
const action = async (p, key) => {
  const selector = '[data-action="' + key + '"]';
  if ((["newTask", "routines", "intervals", "shortcut:1"].includes(key)) &&
      !(await p.isVisible(selector)) && (await p.isVisible(".native-focus")) &&
      key !== "intervals") await action(p, "focusSetup");
  if (key === "intervals" && await p.isVisible(".native-focus") &&
      !(await p.isVisible(selector))) return action(p, "focusSetup");

  if (["go:2", "go:4", "startBreak", "skipBreak"].includes(key) && !(await p.isVisible(selector)))
    await p.click("nav .quick-menu");
  const modal = p.locator("dialog[open] " + selector).first();
  if (await modal.isVisible()) await modal.click();
  else await p.locator(selector).first().click();
  if (key === "return") await p.waitForSelector("nav:visible");
  if (key === "go:2" || key === "cancel") await p.waitForSelector("dialog#choices[open], dialog:not(#preferences)[open]", { state: "hidden" });
};
const clickTab = (p, n) => action(p, "go:" + n);
async function open(context, url) {
  const p = await context.newPage();
  p.setDefaultTimeout(6000);
  p.on("pageerror", (err) => errors.push(err.message));
  await p.goto(url);
  await p.waitForSelector(".hero");
  return p;
}
async function ready(p) {
  await p.waitForFunction(
    async () => !!(await navigator.serviceWorker.getRegistration())?.active,
  );
}
async function addTask(p, title) {
  if (!(await p.isVisible('[data-action="newTask"]'))) await clickTab(p, 2);
  await action(p, "newTask");
  await p.fill("#task input", title);
  await p.click("#task button");
  if (await p.isVisible(".focus")) await clickTab(p, 0);
}
async function openDuration(p) {
  await p.waitForSelector("dialog.leaving", { state: "hidden" });
  if (!(await p.isVisible("[data-picker=duration]"))) await action(p, "focusSetup");
  await p.locator("dialog[open] [data-picker=duration]").first().click();
}
async function setMinutes(p, n) {
  await openDuration(p);
  await p.fill("#custom-minutes", String(n));
  await p.click(".custom-time .primary");
  await p.waitForSelector("#choices", { state: "hidden" });
  if (await p.isVisible(".native-focus-setup")) await action(p, "cancel");
}
async function release(browser, url) {
  const context = await browser.newContext({
    locale: "ru-RU",
    viewport: { width: 390, height: 844 },
    isMobile: true,
    hasTouch: true,
  });
  const p = await open(context, url);
  await ready(p);
  await p.waitForSelector("html:not([data-saving])");
  await p.reload();
  await p.waitForSelector(".hero");
  const version = await p.evaluate(async () => {
    const keys = await caches.keys();
    const version = keys.find((k) => k.startsWith("focuselle-day:"));
    return {
      version,
      size: (await (await caches.open(version)).keys()).length,
      controller: navigator.serviceWorker.controller?.scriptURL,
    };
  });
  assert.equal(version.size, 16);
  assert.equal(version.controller, url + "sw.js");
  await clickTab(p, 2);
  await setMinutes(p, 60);
  await action(p, "run");
  await p.waitForSelector("#digits");
  await p.waitForTimeout(1100);
  await action(p, "pause");
  const remaining = await p.innerText("#digits");
  await p.waitForSelector("html:not([data-saving])");
  await p.reload();
  await clickTab(p, 2);
  assert.equal(await p.innerText("#digits"), remaining);
  await action(p, "pause");
  updated = true;
  await p.evaluate(async () => {
    const r = await navigator.serviceWorker.ready;
    await r.update();
  });
  await p.waitForFunction(
    async () => !!(await navigator.serviceWorker.getRegistration()).waiting,
  );
  await clickTab(p, 0);
  await clickTab(p, 4);
  assert(await p.isVisible("#update"));
  assert(!(await p.isVisible("#error button")));
  await action(p, "return");
  assert(await p.isVisible("main .more-page [data-more-remaining]"));
  await clickTab(p, 2);
  assert(await p.isVisible("#digits"));
  await p.close();
  const next = await open(context, url);
  await ready(next);
  await next.reload();
  await next.waitForSelector("body[data-build=next]");
  await clickTab(next, 2);
  assert(await next.isVisible("#digits"));
  assert(
    !(await next.evaluate(
      async (name) => (await caches.keys()).includes(name),
      version.version,
    )),
  );
  await action(next, "stop");
  await next.waitForSelector(".history .row");
  assert.equal(await next.locator(".history .row").count(), 1);
  await context.close();
  console.log("OK install, pause, reload, resume, update, one history entry");
}
async function tabs(browser, url) {
  const context = await browser.newContext({ locale: "en-US" });
  const a = await open(context, url);
  const b = await open(context, url);
  await addTask(a, "Original");
  await b
    .locator(".home-queue")
    .getByText("Original", { exact: true })
    .waitFor();
  await action(b, "newGoal");
  await addTask(a, "Other window");
  await b.click("#goal .primary");
  await b.waitForSelector("#error button");
  assert.match(await b.innerText("#error"), /another tab/);
  await b.reload();
  await b
    .locator(".home-queue")
    .getByText("Other window", { exact: true })
    .waitFor();
  assert.equal(await b.locator(".home-queue .entry").count(), 2);
  // Simulate a failed disk write without touching storage outside the test context.
  await b.evaluate(() => {
    const original = IDBDatabase.prototype.transaction;
    IDBDatabase.prototype.transaction = function (...args) {
      if (args[1] === "readwrite") {
        IDBDatabase.prototype.transaction = original;
        throw new DOMException("Test", "QuotaExceededError");
      }
      return original.apply(this, args);
    };
  });
  await addTask(b, "Retry me");
  await b.waitForSelector("#error button");
  assert.match(await b.innerText("#error"), /Retry/);
  await b.click("#error button");
  await b.waitForSelector("#error button", { state: "detached" });
  await b.reload();
  await b
    .locator(".home-queue")
    .getByText("Retry me", { exact: true })
    .waitFor();
  // Simulate a reload while the transaction is still awaiting the revision.
  await b.evaluate(() => {
    const get = IDBObjectStore.prototype.get;
    IDBObjectStore.prototype.get = function (...args) {
      if (this.transaction.mode === "readwrite") {
        const keepAlive = () => {
          get.call(this, "v1").onsuccess = keepAlive;
        };
        keepAlive();
        return {};
      }
      return get.apply(this, args);
    };
  });
  await addTask(b, "Interrupted");
  await b.reload();
  await b
    .locator(".home-queue")
    .getByText("Interrupted", { exact: true })
    .waitFor();
  await b.waitForSelector("html:not([data-saving])");
  await b.reload();
  await b.waitForSelector(".home-queue");
  assert.equal(await b.locator(".home-queue .entry").count(), 4);
  await context.close();
  console.log("OK concurrent windows, stale save rejected, storage retry");
}
async function edgeCases(browser, url) {
  const context = await browser.newContext({
    locale: "ru-RU",
    isMobile: true,
    hasTouch: true,
    viewport: { width: 320, height: 660 },
    colorScheme: "light",
  });
  const p = await open(context, url);
  await p.clock.install({ time: new Date(2026, 11, 15, 12, 0) });
  await clickTab(p, 0);
  await clickTab(p, 4);
  await action(p, "theme:lightMode");
  await action(p, "return");
  await clickTab(p, 2);
  assert(await p.locator("html:not(.dark)").count());
  await p.screenshot({
    path: ".build/" + engine + "-compact-focus.png",
    animations: "disabled",
  });
  await openDuration(p);
  await p.locator(".adjust [role=slider]").press("ArrowRight");
  assert.equal(await p.inputValue("#custom-minutes"), "26");
  await p.locator(".adjust [role=slider]").press("ArrowLeft");
  await action(p, "moreTime");
  assert.equal(await p.inputValue("#custom-minutes"), "30");
  const rectScale = await p.locator(".adjust [role=slider]").boundingBox();
  const xStart = rectScale.x + rectScale.width / 2,
    yStart = rectScale.y + 20;
  await p.mouse.move(xStart, yStart);
  await p.mouse.down();
  await p.mouse.move(xStart - 45, yStart, { steps: 10 });
  await p.mouse.up();
  await p.click(".custom-time .primary");
  assert.equal(await p.innerText(".timer"), "35:00");
  for (const duration of [10, 20, 30, 60, 90]) {
    await setMinutes(p, duration);
    assert.equal(await p.innerText(".timer"), duration + ":00");
    assert.equal(await p.locator("select:visible").count(), 0);
  }
  await openDuration(p);
  await p.screenshot({
    path: ".build/" + engine + "-compact-duration.png",
    animations: "disabled",
  });
  await p.fill("#custom-minutes", "5");
  await p.click(".custom-time .primary");
  await p.waitForSelector("#choices", { state: "hidden" });
  if (await p.isVisible(".native-focus-setup")) await action(p, "cancel");
  await action(p, "run");
  await p.clock.fastForward(301000);
  await p.waitForSelector(".history .row");
  await p.waitForSelector("html:not([data-saving])");
  await p.reload();
  await clickTab(p, 2);
  assert.equal(await p.locator(".history .row").count(), 1);
  assert.match(await p.innerText(".history"), /5 мин/);
  assert.match(await p.innerText(".focus h2"), /Перерыв/);
  await action(p, "stop");
  await action(p, "routines");
  await action(p, "cycle:1");
  assert.equal(await p.innerText(".timer"), "50:00");
  await action(p, "run");
  await p.clock.fastForward(50 * 60000);
  await p.waitForSelector(".focus h2:text('Перерыв')");
  assert.match(await p.innerText("#digits"), /10:00|09:5/);
  await p.clock.fastForward(10 * 60000);
  await p.waitForSelector(".focus h2:text('Свободный фокус')");
  assert.match(await p.innerText("#digits"), /50:00|49:5/);
  assert.equal(await p.locator(".history .row").count(), 2);
  await action(p, "stop");
  await action(p, "intervals");
  await action(p, "phase:long");
  assert.equal(await p.innerText(".timer"), "15:00");
  await clickTab(p, 0);
  await clickTab(p, 4);
  await p.uncheck("[name=autoAdvance]");
  await action(p, "return");
  await clickTab(p, 2);
  await action(p, "run");
  await p.clock.fastForward(901000);
  await p.waitForSelector(".native-focus [data-action=focusSetup]");
  assert.equal(await p.innerText(".timer"), "50:00");
  await clickTab(p, 0);
  await action(p, "newGoal");
  await p.click("#goal [data-picker]");
  const picker = p.locator("#choices");
  await picker.locator(".sheet-grip").click({ trial: true });
  await p.touchscreen.tap(22, 22);
  await picker.waitFor({ state: "hidden" });
  await p.fill("#goal input[name=target]", "57");
  await p.click("#goal [data-picker]");
  const handle = picker.locator(".sheet-grip");
  await handle.click({ trial: true });
  const rect = await handle.boundingBox();
  const x = rect.x + rect.width / 2;
  await p.mouse.move(x, rect.y + 14);
  await p.mouse.down();
  await p.mouse.move(x, rect.y + 136, { steps: 10 });
  assert(await picker.evaluate((el) => el.classList.contains("dragging")));
  await p.mouse.up();
  await picker.waitFor({ state: "hidden" });
  assert.equal(await p.inputValue("#goal input[name=target]"), "57");
  await p.fill("#goal input[name=target]", "30");
  await p.click("#goal [data-picker]");
  await p.fill("#choices input", "не существует");
  assert(await p.isVisible("#choices p"));
  await p.fill("#choices input", "тишине");
  await p.keyboard.press("ArrowDown");
  await p.keyboard.press("Enter");
  assert.match(await p.innerText("#goal [data-picker]"), /тишине/);
  await p.click("#goal .primary");
  await p.click(".goal");
  await p.fill("#goal input[name=target]", "45");
  await p.click("#goal .primary");
  assert.match(await p.innerText(".goal"), /45 мин/);
  await p.click(".goal");
  await action(p, "removeGoal:rest1");
  await action(p, "confirm-removeGoal:rest1");
  assert.equal(await p.locator(".goal").count(), 0);
  await clickTab(p, 1);
  await action(p, "quickAdd");
  await action(p, "catalog");
  await action(p, "detail:rest1");
  await action(p, "favorite:rest1");
  await p.click("[data-picker=filter]");
  await p.click("#choices [data-index='2']");
  assert.equal(await p.locator("#rows .row").count(), 1);
  await action(p, "detail:rest1");
  await action(p, "hide:rest1");
  await action(p, "back");
  await action(p, "cancel");
  await clickTab(p, 0);
  await clickTab(p, 4);
  await action(p, "restore");
  assert(!(await p.isVisible("[data-action=restore]")));
  await action(p, "return");
  await clickTab(p, 1);
  await action(p, "quickAdd");
  await action(p, "catalog");
  await action(p, "edit");
  await p.screenshot({
    path: ".build/" + engine + "-compact-editor.png",
    animations: "disabled",
  });
  await p.fill("#editor [name=name]", "  ");
  await p.click("#editor .primary");
  assert(await p.isVisible("#editor"));
  await p.fill("#editor [name=name]", "Я".repeat(160));
  await p.click("#editor .primary");
  await p.click("#rows .quiet");
  await p.locator('dialog [data-action^="edit:"]').click();
  await p.fill("#editor [name=name]", "Книга");
  await p.click("#editor .primary");
  await p.click("#rows .quiet");
  await p.locator('dialog [data-action^="confirm:"]').click();
  await p.click("dialog .destructive");
  assert(!(await p.isVisible("#rows .quiet")));
  await context.close();
  console.log(
    "OK compact duration, timer expiration, goals, keyboard search, favorites, reset, edit and delete",
  );
}
async function activityFlow(browser, url) {
  const ctx = await browser.newContext({
    locale: "ru-RU",
    isMobile: true,
    hasTouch: true,
    viewport: { width: 390, height: 844 },
  });
  const p = await open(ctx, url);
  await p.clock.install({ time: new Date(2026, 11, 16, 10, 0) });
  const tap = (key) => action(p, key);
  const mode = (key) => p.click('dialog [data-action^="' + key + ':"]');
  const shot = async (n) => {
    await p.waitForTimeout(360);
    await p.screenshot({ path: ".build/mobile-" + engine + "-" + n + ".png" });
  };
  await tap("go:0");
  await shot("home");
  await tap("suggest");
  await shot("picks");
  await mode("begin");
  await shot("modes");
  await mode("watch");
  await p.clock.fastForward(62000);
  await tap("go:1");
  await tap("pauseWatch");
  await p.clock.fastForward(63000);
  await tap("go:0");
  assert.match(await p.innerText("#activityTime"), /^01:0/);
  await tap("finish");
  await tap("actions");
  await shot("actions");
  await tap("addToday");
  await p.fill("#quick-add [name=name]", "Книга");
  await p.click("#quick-add .primary");
  await tap("go:0");
  await p.click(".hero .primary");
  await mode("pom");
  await tap("shortcut:1");
  await shot("focus");
  await tap("run");
  await p.clock.fastForward(120000);
  await tap("go:3");
  await shot("bar");
  await tap("pause");
  await p.waitForSelector("html:not([data-saving])");
  await p.reload();
  await p.waitForSelector("#digits");
  await tap("go:2");
  assert.match(await p.innerText(".focus h2"), /Книга/);
  await tap("startBreak");
  await p.clock.fastForward(65000);
  await tap("stop");
  assert.deepEqual(await p.locator(".metrics strong").allTextContents(), [
    "2",
    "2",
    "3",
  ]);
  assert.equal(await p.locator(".entry .check").count(), 1);
  await tap("actions");
  await tap("logTime");
  await p.fill("#manual [name=minutes]", "11");
  await p.click("#manual .primary");
  await p.waitForSelector("dialog[open]", { state: "hidden" });
  assert(await p.isVisible("main .more-feedback"));
  assert.equal(await p.locator('nav [aria-current="page"]').getAttribute("data-action"), "actions");
  await tap("go:0");
  assert.equal(await p.locator(".metrics strong").last().innerText(), "14");
  await tap("go:4");
  const item = {
    id: "book1",
    name: "Поездка",
    category: "work",
    energy: 1,
    minutes: 20,
    resource: "none",
  };
  const data = {
    format: "focuselle-plan-1",
    plans: [{ id: "trip1", item, day: "2026-12-16", startMinute: 900 }],
  };
  const upload = async (payload = data) =>
    p.setInputFiles("[name=planFile]", {
      name: "plan.json",
      mimeType: "application/json",
      buffer: Buffer.from(JSON.stringify(payload)),
    });
  await p.evaluate(() => {
    const put = IDBObjectStore.prototype.put;
    IDBObjectStore.prototype.put = function (snapshot, key) {
      if (snapshot.plans?.some((plan) => plan.id === "trip1")) {
        IDBObjectStore.prototype.put = put;
        const tx = this.transaction;
        if (typeof tx.commit === "function") tx.commit = () => tx.abort();
        else queueMicrotask(() => tx.abort());
      }
      return put.call(this, snapshot, key);
    };
  });
  await upload();
  await p.waitForSelector('#transfer-status:text("План не сохранён")');
  assert.equal(await p.locator('[data-action="importPlan"]').isDisabled(), true);
  const savedBeforeRetry = await p.evaluate(() => new Promise((resolve, reject) => {
    const request = indexedDB.open("focuselle", 1);
    request.onerror = () => reject(request.error);
    request.onsuccess = () => {
      const db = request.result;
      const get = db.transaction("day").objectStore("day").get("v1");
      get.onsuccess = () => {
        resolve(get.result?.plans?.some((plan) => plan.id === "trip1"));
        db.close();
      };
      get.onerror = () => { reject(get.error); db.close(); };
    };
  }));
  assert.equal(Boolean(savedBeforeRetry), false);
  await tap("retryPlanImport");
  await p.waitForSelector('#transfer-status:text("Добавлено занятий · 1")');
  assert.equal(await p.locator('[data-action="importPlan"]').isDisabled(), false);
  await upload();
  await p.waitForSelector('#transfer-status:text("Добавлено занятий · 0")');
  const labels = JSON.parse(
    fs.readFileSync(path.join(root, "day.json"), "utf8"),
  ).labels;
  for (const invalidMinute of [-1, 1440]) {
    await upload({
      ...data,
      plans: [
        {
          ...data.plans[0],
          id: "valid-before-corrupt",
          item: { ...item, id: "custom-before-corrupt" },
          startMinute: null,
        },
        { ...data.plans[0], id: "invalid-minute", startMinute: invalidMinute },
      ],
    });
    await p.waitForFunction(
      (message) => document.querySelector("#transfer-status").textContent === message,
      labels.planFileError.ru,
    );
    const unchanged = p.waitForEvent("download");
    await tap("exportPlan");
    assert.deepEqual(
      JSON.parse(fs.readFileSync(await (await unchanged).path(), "utf8")).plans,
      data.plans,
    );
    await upload();
    await p.waitForSelector('#transfer-status:text("Добавлено занятий · 0")');
  }
  const saved = p.waitForEvent("download");
  await tap("exportPlan");
  const result = JSON.parse(
    fs.readFileSync(await (await saved).path(), "utf8"),
  );
  assert.deepEqual(result.plans, data.plans);
  await tap("return");
  assert(await p.isVisible("main .more-page"));
  await tap("go:0");
  await tap("planItem:trip1");
  await tap("schedule:trip1");
  await p.check("#schedule [name=repeat]");
  await p.click("#schedule .primary");
  await tap("planItem:trip1");
  const event = p.waitForEvent("download");
  await tap("remind:trip1");
  assert.match(
    fs.readFileSync(await (await event).path(), "utf8"),
    /TRIGGER:-PT5M/,
  );
  await tap("go:0");
  await tap("go:4");
  const repeated = p.waitForEvent("download");
  await tap("exportPlan");
  assert.equal(
    JSON.parse(fs.readFileSync(await (await repeated).path(), "utf8")).plans
      .length,
    5,
  );
  // An unseen revision from another tab must not become an import success.
  await p.waitForSelector("html:not([data-saving])");
  await p.evaluate(() => new Promise((resolve, reject) => {
    const request = indexedDB.open("focuselle", 1);
    request.onerror = () => reject(request.error);
    request.onsuccess = () => {
      const db = request.result;
      const tx = db.transaction("day", "readwrite");
      const store = tx.objectStore("day");
      const get = store.get("v1");
      get.onsuccess = () => {
        const snapshot = get.result;
        store.put({ ...snapshot, revision: snapshot.revision + 1 }, "v1");
      };
      tx.oncomplete = () => { db.close(); resolve(); };
      tx.onabort = () => { db.close(); reject(tx.error); };
    };
  }));
  const conflictFile = {
    ...data,
    plans: [{ ...data.plans[0], id: "retry-after-conflict", startMinute: null }],
  };
  await upload(conflictFile);
  await p.waitForSelector('#transfer-status:text("План не добавлен")');
  assert.equal(await p.locator('[data-action="importPlan"]').isDisabled(), false);
  await tap("return");
  await tap("go:4");
  await upload(conflictFile);
  await p.waitForSelector('#transfer-status:text("Добавлено занятий · 1")');
  await upload(conflictFile);
  await p.waitForSelector('#transfer-status:text("Добавлено занятий · 0")');
  await ctx.close();
  console.log(
    "OK suggestions, stopwatch, plan focus, manual log, merge, repeat and calendar",
  );
}

(async () => {
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  const url = "http://127.0.0.1:" + server.address().port + "/mobile/";
  let browser;
  try {
    browser =
      engine === "webkit"
        ? await webkit.launch()
        : await chromium.launch((process.env.PWA_CHROMIUM ? {executablePath:process.env.PWA_CHROMIUM} : { channel: "chrome" }));
    await activityFlow(browser, url);
    await release(browser, url);
    updated = false;
    await tabs(browser, url);
    await edgeCases(browser, url);
    assert.deepEqual(errors, []);
    console.log(engine, "release passed");
  } finally {
    await browser?.close();
    server.close();
    server.closeAllConnections();
  }
})();
