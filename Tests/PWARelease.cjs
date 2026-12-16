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
const action = (p, key) =>
  p
    .locator('[data-action="' + key + '"]')
    .first()
    .click();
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
  await action(p, "newTask");
  await p.fill("#task input", title);
  await p.click("#task button");
}
async function setMinutes(p, n) {
  await p.click("[data-picker=duration]");
  await p
    .locator("#choices [data-index]")
    .filter({ hasText: new RegExp("^" + n + " ") })
    .click();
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
  assert.equal(version.size, 8);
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
  await clickTab(p, 4);
  assert(await p.isVisible("#update"));
  assert(!(await p.isVisible("#error button")));
  await action(p, "return");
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
    .locator(".today-tasks")
    .getByText("Original", { exact: true })
    .waitFor();
  await action(b, "newGoal");
  await addTask(a, "Other window");
  await b.click("#goal .primary");
  await b.waitForSelector("#error button");
  assert.match(await b.innerText("#error"), /another tab/);
  await b.reload();
  await b
    .locator(".today-tasks")
    .getByText("Other window", { exact: true })
    .waitFor();
  assert.equal(await b.locator("[name=taskDone]").count(), 2);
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
    .locator(".today-tasks")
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
    .locator(".today-tasks")
    .getByText("Interrupted", { exact: true })
    .waitFor();
  await b.waitForSelector("html:not([data-saving])");
  await b.reload();
  await b.waitForSelector(".today-tasks");
  assert.equal(await b.locator("[name=taskDone]").count(), 4);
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
  await clickTab(p, 4);
  await p.click("[data-picker=theme]");
  await p.click("#choices [data-index='1']");
  await action(p, "return");
  await clickTab(p, 2);
  assert(await p.locator("html:not(.dark)").count());
  await p.screenshot({
    path: ".build/" + engine + "-compact-focus.png",
    animations: "disabled",
  });
  await p.locator("[data-picker=duration]").press("Enter");
  await p.keyboard.press("ArrowRight");
  await p.keyboard.press("Enter");
  assert.equal(await p.innerText(".timer"), "30:00");
  for (const duration of [10, 20, 30, 60, 90]) {
    await setMinutes(p, duration);
    assert.equal(await p.innerText(".timer"), duration + ":00");
    assert.equal(await p.locator("select:visible").count(), 0);
  }
  await p.click("[data-picker=duration]");
  await p.screenshot({
    path: ".build/" + engine + "-compact-duration.png",
    animations: "disabled",
  });
  await p.click('#choices [data-index="0"]');
  await action(p, "run");
  await p.clock.fastForward(301000);
  await p.waitForSelector(".history .row");
  await p.waitForSelector("html:not([data-saving])");
  await p.reload();
  await clickTab(p, 2);
  assert.equal(await p.locator(".history .row").count(), 1);
  assert.match(await p.innerText(".history"), /5 мин/);
  await clickTab(p, 0);
  await action(p, "newGoal");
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
  await action(p, "catalog");
  await action(p, "detail:rest1");
  await action(p, "favorite:rest1");
  await p.click("[data-picker=filter]");
  await p.click("#choices [data-index='2']");
  assert.equal(await p.locator("#rows .row").count(), 1);
  await action(p, "detail:rest1");
  await action(p, "hide:rest1");
  await action(p, "back");
  await clickTab(p, 4);
  await action(p, "restore");
  assert(!(await p.isVisible("[data-action=restore]")));
  await action(p, "return");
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
(async () => {
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  const url = "http://127.0.0.1:" + server.address().port + "/mobile/";
  let browser;
  try {
    browser =
      engine === "webkit"
        ? await webkit.launch()
        : await chromium.launch({ channel: "chrome" });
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
