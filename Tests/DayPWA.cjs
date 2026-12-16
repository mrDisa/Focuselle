const { chromium, webkit } = require("playwright");
const assert = require("node:assert/strict");
const http = require("node:http");
const fs = require("node:fs");
const path = require("node:path");
const types = {
  ".html": "text/html",
  ".css": "text/css",
  ".js": "text/javascript",
  ".json": "application/json",
  ".webmanifest": "application/manifest+json",
  ".png": "image/png",
};
async function contrast(page, selectors) {
  const pairs = await page.evaluate((list) => {
    function luminance(css) {
      const [r, g, b] = css
        .match(/[.\d]+/g)
        .map(Number)
        .map((n) => n / 255)
        .map((v) => (v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4));
      return 0.2126 * r + 0.7152 * g + 0.0722 * b;
    }
    return list.map((selector) => {
      const el = document.querySelector(selector);
      let parent = el;
      while (
        parent &&
        getComputedStyle(parent).backgroundColor === "rgba(0, 0, 0, 0)"
      )
        parent = parent.parentElement;
      const bg = getComputedStyle(parent).backgroundColor;
      const fg = getComputedStyle(el).color;
      const [low, high] = [luminance(bg), luminance(fg)].sort((a, b) => a - b);
      return [selector, ((high + 0.05) / (low + 0.05)).toFixed(2)];
    });
  }, selectors);
  for (const [selector, ratio] of pairs)
    assert(Number(ratio) >= 4.5, selector + " contrast " + ratio);
  console.log(
    pairs.map(([selector, ratio]) => selector + "=" + ratio).join(" "),
  );
}

const base = process.env.PWA_ROOT ? "/mobile/" : "/";
function serve() {
  const server = http.createServer((request, response) => {
    const file =
      request.url === base ? "index.html" : path.basename(request.url);
    const type = types[path.extname(file)];
    const local = path.join(
      process.env.PWA_ROOT || path.join(__dirname, "../pwa"),
      file,
    );
    if (!type || !fs.existsSync(local)) return response.writeHead(404).end();
    response.writeHead(200, {
      "Content-Type": type,
      "Cache-Control": "no-store",
    });
    fs.createReadStream(local).pipe(response);
  });
  return new Promise((resolve) =>
    server.listen(0, "127.0.0.1", () => resolve(server)),
  );
}
(async () => {
  const safari = process.argv.includes("--webkit");
  const browser = await (safari ? webkit : chromium).launch(
    safari ? {} : { channel: "chrome" },
  );
  const engine = safari ? "webkit" : "chrome";
  let server;
  try {
    for (const locale of ["ru-RU", "en-US"]) {
      const p = await browser.newPage({
        locale,
        isMobile: true,
        hasTouch: true,
        viewport: { width: 390, height: 844 },
      });
      const errors = [];
      p.on("pageerror", (e) => {
        errors.push(e.message);
        console.error(e.message);
      });
      p.setDefaultTimeout(4000);
      const click = (a) =>
        p
          .locator('[data-action="' + a + '"]')
          .first()
          .click();
      const pick = async (key, value, scope = "main") => {
        const trigger = p.locator(scope + ' [data-picker="' + key + '"]');
        const index = await trigger.evaluate(
          (el, v) =>
            [...el.nextElementSibling.options].findIndex((o) => o.value === v),
          value,
        );
        assert(index >= 0, key + " has option " + value);
        await trigger.click();
        await p.locator('#choices [data-index="' + index + '"]').click();
        await p.waitForSelector("#choices", { state: "hidden" });
      };
      const snap = async (name) => {
        await p.waitForTimeout(270);
        return p.screenshot({
          path: ".build/" + engine + "-" + locale + "-" + name + ".png",
        });
      };
      await p.clock.install({ time: new Date(2026, 11, 15, 10, 0) });
      server = await serve();
      const origin = "http://127.0.0.1:" + server.address().port + base;
      if (locale === "ru-RU") {
        const failed = await browser.newPage({
          locale,
          viewport: { width: 320, height: 660 },
        });
        await failed.route("**/day.json", (route) =>
          route.fulfill({ status: 503, body: "Unavailable" }),
        );
        await failed.goto(origin);
        await failed.waitForSelector(".failure button", { timeout: 4000 });
        await failed.unroute("**/day.json");
        await failed.click(".failure button");
        await failed.waitForSelector(".hero", { timeout: 4000 });
        await failed.close();
      }
      await p.goto(origin);
      await p.waitForSelector(".hero");
      await snap("today");
      await contrast(p, [
        ".hero .primary",
        ".hero p",
        ".metrics small",
        ".chips span",
      ]);
      await p.locator(".swap").focus();
      await p.keyboard.press("Enter");
      assert(await p.locator("dialog[open]").isVisible());
      await snap("choose");
      assert(
        await p.locator("dialog button.close").evaluate((el) => {
          const icon = el.querySelector("svg").getBoundingClientRect();
          const rect = el.getBoundingClientRect();
          return (
            icon.width <= 24 &&
            Math.abs(icon.x + icon.width / 2 - rect.x - rect.width / 2) < 1
          );
        }),
      );
      await p.keyboard.press("Escape");
      assert(
        await p
          .locator(".swap")
          .evaluate((el) => document.activeElement === el),
      );
      await click("go:4");
      assert(!(await p.isVisible("#update")));
      assert.equal(await p.innerText("#error"), "");
      await snap("settings");
      assert(!(await p.isVisible("nav")));
      for (const key of ["interests", "resources"]) {
        await click("list:" + key);
        const first = p.locator("#personalize input").first();
        await first.check();
        if (key === "interests") await snap("interests");
        await p.keyboard.press("Escape");
        await click("list:" + key);
        assert(!(await first.isChecked()));
        await first.check();
        await p.click("#personalize .primary");
        await click("list:" + key);
        assert(await first.isChecked());
        await first.uncheck();
        await p.click("#personalize .primary");
      }
      await p.fill("[name=dayEnd]", "22:30");
      await pick("window", "30");
      assert.equal(await p.inputValue("[name=dayEnd]"), "22:30");
      await p.fill("[name=dayEnd]", "23:00");
      await pick("window", "60");
      await pick("language", locale === "ru-RU" ? "en" : "ru");
      assert.equal(
        await p.getAttribute("html", "lang"),
        locale === "ru-RU" ? "en" : "ru",
      );
      await pick("language", "auto");
      await click("checkUpdate");
      await p.waitForSelector("[data-action=checkUpdate]:enabled");
      await click("routines");
      await snap("routines");
      await click("scenario:easy");
      assert.equal(await p.inputValue("[name=duration]"), "5");
      await click("routines");
      await click("scenario:life");
      await pick("duration", "30");
      assert.match(await p.innerText(".choose-routine"), /Свой режим|Custom/);
      await pick("duration", "45");
      assert.match(
        await p.innerText(".choose-routine"),
        /Концентрация|Deep focus|Concentration|Focus/i,
      );
      await pick("duration", "25");
      await pick("appearance", "classic");
      await p.locator("[name=tabLabels]").check();
      await click("return");
      assert(await p.locator("nav button span").first().isVisible());
      await snap("classic");
      await click("go:4");
      await p.locator("[name=tabLabels]").uncheck();
      await pick("appearance", "ios");
      await click("return");
      await click("newGoal");
      await pick("activity", "rest1", "#goal");
      await p.click("#goal .primary");
      await click("choose");
      await click("cancel");
      await click("go:1");
      await snap("planner");
      await contrast(p, [".weekstrip .primary"]);
      await click("date:5");
      await click("date:today");
      await click("catalog");
      await snap("library");
      await p.fill("[name=search]", "No results 123456");
      assert.equal(await p.locator("#rows .row").count(), 0);
      await p.fill("[name=search]", "");
      await click("edit");
      await snap("editor");
      await p.fill("dialog [name=name]", "Deep work");
      await pick("category", "work", "#editor");
      await pick("minutes", "15", "#editor");
      assert.equal(await p.inputValue("#editor [name=name]"), "Deep work");
      await p.click("#editor .primary");
      await p.locator('[data-action^="add:"]').first().click();
      await click("back");
      await p.click(".entry");
      await p.locator('[data-action^="schedule:"]').click();
      await p.fill("[name=time]", "10:30");
      await p.click("#schedule button");
      await click("catalog");
      await click("detail:rest1");
      await click("habit:rest1");
      await click("detail:rest1");
      await click("scheduleNew:rest1");
      await p.fill("[name=time]", "10:31");
      await p.click("#schedule button");
      assert(await p.locator("#schedule [role=alert]").innerText());
      await snap("conflict");
      assert.equal(
        await p.locator("[name=time]").getAttribute("aria-invalid"),
        "true",
      );
      await click("cancel");
      await click("add:rest1");
      await click("back");
      await click("go:0");
      await p.locator(".entry").last().click();
      await p.locator('[data-action^="remove:"]').click();
      await click("cancel");
      assert.equal(await p.locator(".entry").count(), 2);
      await click("checkHabit:rest1");
      assert.match(await p.innerText(".goal strong"), /^0 /);
      await click("outside");
      await click("begin:rest1");
      await p.clock.fastForward(120000);
      await click("finish");
      assert.equal(await p.locator(".entry").count(), 2);
      await p.locator(".entry").last().click();
      await p.locator('[data-action^="log:"]').click();
      await p.fill("#log input", "12");
      await p.click("#log button");
      assert.deepEqual(await p.locator(".metrics strong").allTextContents(), [
        "2",
        "0",
        "14",
      ]);
      assert.match(await p.innerText(".goal strong"), /^14 /);
      await p.clock.fastForward(28 * 60000);
      await click("go:0");
      await p.click(".hero .primary");
      await p.clock.fastForward(60000);
      await click("finish");
      await click("go:2");
      await snap("focus");
      await p.click("[data-picker=duration]");
      await snap("durations");
      assert.equal(await p.locator("#choices [data-index]").count(), 9);
      await p.click('#choices [data-index="8"]');
      assert.equal(await p.innerText(".timer"), "90:00");
      assert(!(await p.isVisible("#choices")));
      await click("newTask");
      await snap("task-editor");
      await p.fill("#task input", "Reading");
      await p.click("#task button");
      await click("newTask");
      await p.fill("#task input", "Editing");
      await p.click("#task button");
      await p.click("[data-picker=taskId]");
      await snap("tasks");
      await p.locator("#choices [data-index='1']").click();
      assert.equal(await p.innerText("[data-picker=taskId]"), "Reading");
      assert(
        !(await p
          .locator("nav")
          .evaluate((el) => el.classList.contains("labeled"))),
      );
      await pick("duration", "5");
      await click("run");
      assert.equal(await p.innerText(".focus h2"), "Reading");
      await p.clock.fastForward(61000);
      await click("pause");
      await click("stop");
      await click("go:0");
      assert.deepEqual(await p.locator(".metrics strong").allTextContents(), [
        "3",
        "1",
        "16",
      ]);
      await click("report:56");
      assert.equal(await p.locator(".chart div").count(), 56);
      await click("go:0");
      await click("report:30");
      await snap("progress");
      await click("go:4");
      await pick("theme", "systemMode");
      await click("return");
      for (const colorScheme of ["dark", "light"]) {
        await p.emulateMedia({ colorScheme });
        for (const width of [320, 390, 430, 768, 1280]) {
          await p.setViewportSize({ width, height: 844 });
          for (let i = 0; i < 5; i++) {
            await click("go:" + i);
            assert(
              await p.evaluate(
                () => document.documentElement.scrollWidth <= innerWidth,
              ),
              [engine, locale, width, i].join(" "),
            );
            if ([320, 390, 1280].includes(width) && i === 4)
              await snap(colorScheme + "-prefs-" + width);
            if (width === 390 && i === 0)
              await contrast(p, [
                ".hero .primary",
                ".hero p",
                ".metrics small",
                ".chips span",
              ]);
            if (width === 390 && i === 1)
              await contrast(p, [".weekstrip .primary"]);
            if (width === 320 && i === 0) await snap(colorScheme + "-narrow");
            if (i === 4) await click("return");
          }
        }
      }
      await p.setViewportSize({ width: 390, height: 844 });
      await p.emulateMedia({ reducedMotion: "reduce" });
      await p.evaluate(() => (document.documentElement.dir = "rtl"));
      const zoom = await p.addStyleTag({ content: "body {zoom:2}" });
      for (let page = 0; page < 5; page++) {
        await click("go:" + page);
        assert(
          await p.evaluate(
            () => document.documentElement.scrollWidth <= innerWidth + 1,
          ),
          engine + " RTL at 200%, page " + page,
        );
      }
      await click("return");
      await zoom.evaluate((el) => el.remove());
      await p.evaluate(() => (document.documentElement.dir = "ltr"));
      await click("go:0");
      await p.evaluate(() => navigator.serviceWorker.ready.then(() => true));
      // Stop the origin itself. WebKit's offline emulation may bypass service workers.
      await p.waitForSelector("html:not([data-saving])");
      await p.reload();
      await p.waitForSelector(".metrics");
      assert(
        await p.evaluate(() => Boolean(navigator.serviceWorker.controller)),
      );
      await new Promise((resolve) => {
        server.close(resolve);
        server.closeAllConnections();
      });
      if (!safari) await p.context().setOffline(true);
      await p.waitForSelector("html:not([data-saving])");
      await p.reload();
      await p.waitForSelector(".metrics");
      assert.equal(await p.locator(".metrics strong").last().innerText(), "16");
      if (locale === "ru-RU") {
        // Load a legacy queue only in this isolated Playwright context.

        await p.evaluate(async () => {
          const item = {
            id: "book",
            name: "Чтение",
            category: "learn",
            energy: 0,
            resource: "none",
            minutes: 30,
          };
          const focus = { id: "focusTitle" };
          const history = [];
          const now = new Date();
          for (let i = 0; i < 56; i++) {
            const start = new Date(now).setDate(now.getDate() - i);
            if ([1, 4, 8, 11, 12, 16, 19, 23, 26, 27].includes(i)) continue;
            const minutes = [75, 0, 45, 95, 0, 25, 60][i % 7];
            history.push({
              item: focus,
              start: start - 5400000,
              elapsed:
                (i < 7
                  ? minutes
                  : [25, 35, 65, 20, 45, 10, 35][Math.floor(i / 7) - 1]) *
                60000,
              focus: true,
            });
          }
          for (const [index, name] of ["Зарядка", "Завтрак", "Почта"].entries())
            history.push({
              item: { ...item, id: name, name },
              start: Date.now() - (3 - index) * 7200000,
              elapsed: 900000,
            });
          // Exercise real day-over-day comparisons and a zero-minute completion.
          const yesterday = new Date(now).setDate(now.getDate() - 1);
          history.push(
            { item: focus, start: yesterday, elapsed: 60 * 60000, focus: true },
            { item, start: yesterday, elapsed: 15 * 60000 },
            { item, start: yesterday, elapsed: 30 * 60000 },
            {
              item,
              start: new Date(now).setDate(now.getDate() - 8),
              elapsed: 0,
              manual: true,
            },
          );
          const db = await new Promise((resolve) => {
            const open = indexedDB.open("focuselle");
            open.onsuccess = () => resolve(open.result);
          });
          const transaction = db.transaction("day", "readwrite");
          transaction.objectStore("day").put(
            {
              theme: "darkMode",
              date: now.toDateString(),
              history,
              own: [item],
              queue: [item, { ...item, id: "walk", name: "Прогулка" }],
              goals: [{ item: focus, target: 90 }],
            },
            "v1",
          );
          await new Promise((resolve) => (transaction.oncomplete = resolve));
          db.close();
        });
        await p.setViewportSize({ width: 390, height: 844 });
        await p.reload();
        await p.waitForSelector(".entry");
        await p.waitForTimeout(300);
        assert.equal(await p.locator(".entry").count(), 2);
        assert.equal(await p.innerText(".hero h2"), "Чтение");
        await snap("history");
        console.log(
          "Web layout",
          await p.evaluate(() =>
            Object.fromEntries(
              [
                ".hero",
                ".hero .primary",
                ".metrics",
                ".month",
                ".trends",
                "nav",
              ].map((key) => {
                const box = document.querySelector(key).getBoundingClientRect();
                return [key, [box.width, box.height]];
              }),
            ),
          ),
        );
        await click("go:4");
        await pick("theme", "lightMode");
        await click("return");
        await snap("history-light");
        await contrast(p, [".gain"]);
        await click("go:4");
        await pick("theme", "darkMode");
        await click("return");
        assert.equal(await p.locator(".cells .logged").count(), 1);
        assert.equal(await p.locator(".metrics .gain").count(), 3);
        await contrast(p, [".gain"]);
        await click("report:7");
        await snap("week");
        await click("go:0");
        await p.setViewportSize({ width: 320, height: 660 });
        await snap("history-small");
        assert(
          await p.evaluate(
            () =>
              document.querySelector(".trends").getBoundingClientRect()
                .bottom <=
              document.querySelector("nav").getBoundingClientRect().top,
          ),
          "Chart under tab bar",
        );
        await p.setViewportSize({ width: 390, height: 844 });
        await click("go:1");
        await p.waitForTimeout(300);
        await snap("queue");
        await p.locator(".entry").last().click();
        await p.locator('[data-action^="log:"]').click();
        await p.fill("#log input", "0");
        await p.click("#log button");
        await click("go:0");
        assert.deepEqual(await p.locator(".metrics strong").allTextContents(), [
          "4",
          "75",
          "120",
        ]);
        await p.click(".hero .primary");
        await p.clock.fastForward(60000);
        await click("finish");
        await p.reload();
        await p.waitForSelector(".hero");
        assert.equal(await p.locator(".entry .check").count(), 2);
        assert.deepEqual(await p.locator(".metrics strong").allTextContents(), [
          "5",
          "75",
          "121",
        ]);
      }
      assert.deepEqual(errors, []);
      console.log(engine, locale, "passed");
      await p.close();
    }
  } finally {
    server?.close();
    await browser.close();
  }
})();
