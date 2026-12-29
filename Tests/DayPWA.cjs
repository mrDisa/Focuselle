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
    safari ? {} : (process.env.PWA_CHROMIUM ? {executablePath:process.env.PWA_CHROMIUM} : { channel: "chrome" }),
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
      const click = async (a) => {
        if (a === "newTask" && !(await p.isVisible('[data-action="newTask"]')))
          await click("focusSetup");
        if (["go:2", "go:4"].includes(a) && !(await p.isVisible('[data-action="' + a + '"]')))
          await p.click("nav .quick-menu");
        await p
          .locator('[data-action="' + a + '"]')
          .first()
          .click();
        if (a === "return") await p.waitForSelector("nav:visible");
        if (a === "go:2" || a === "cancel") await p.waitForSelector("dialog:not(#preferences)[open]", { state: "hidden" });
      };
      const focusPicker = async (key) => {
        if (!(await p.isVisible('[data-picker="' + key + '"]'))) await click("focusSetup");
        return p.locator('dialog[open] [data-picker="' + key + '"]').first();
      };
      const pick = async (key, value, scope = "main") => {
        if (key === "duration" && await p.isVisible(".native-focus")) {
          await (await focusPicker(key)).click();
          await p.fill("#custom-minutes", String(value));
          await p.click(".custom-time .primary");
          await p.waitForSelector("#choices", { state: "hidden" });
          if (await p.isVisible(".native-focus-setup")) await click("cancel");
          return;
        }

        const trigger = p.locator(scope + ' [data-picker="' + key + '"]');
        if (["duration", "minutes", "window"].includes(key)) {
          await trigger.click();
          await p.fill("#custom-minutes", value);
          await p.click(".custom-time .primary");
          await p.waitForSelector("#choices", { state: "hidden" });
          return;
        }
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
        await p.waitForTimeout(410);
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
      assert.equal(await p.locator(".cells button").count(), 30);
      await click("detailDay:29");
      assert(await p.isVisible(".month output"));
      assert.equal(await p.locator("nav button span").count(), 0);
      assert((await p.locator("nav button").evaluateAll((buttons) => buttons.every((button) => !!button.getAttribute("aria-label")))));
      assert.deepEqual(
        await p.locator("nav button").evaluateAll((buttons) => buttons.map((button) => button.dataset.action)),
        ["go:0", "go:1", "go:3", "actions"],
      );
      await click("go:2");
      assert.equal(await p.locator('nav [aria-current="location"]').getAttribute("data-action"), "actions");
      await p.locator("nav .quick-menu").focus();
      await p.keyboard.press("Enter");
      assert.equal(await p.locator('nav [aria-current="page"]').getAttribute("data-action"), "actions");
      assert(await p.locator('main[data-page="more"] h1').isVisible());
      assert.equal(await p.locator("dialog[open]").count(), 0);
      assert.equal(await p.locator("main .more-action-list button").count(),2);
      assert(await p.locator("main [data-action=logTime]").isVisible());
      assert(await p.locator("main [data-action=account]").isVisible());
      await click("addToday");
      await click("cancel");
      await p.waitForFunction(() => document.activeElement?.matches('.more-action-list [data-action="addToday"]'));
      await click("go:4");
      await click("return");
      await p.waitForFunction(() => document.activeElement?.matches('.more-utility [data-action="go:4"]'));
      assert.equal(await p.locator('nav [aria-current="page"]').getAttribute("data-action"), "actions");
      await click("go:0");
      await pick("window", "20");
      await click("suggest");
      assert(await p.locator('dialog [data-action^="begin:"]').count());
      await click("cancel");
      await click("go:2");
      await pick("duration", "20");
      assert.equal(await p.innerText(".timer"), "20:00");
      await (await focusPicker("duration")).click();
      await p.fill("#custom-minutes", "0");
      await p.click(".custom-time .primary");
      assert(await p.isVisible("#choices"));
      await p.fill("#custom-minutes", "37");
      await p.press("#custom-minutes", "Enter");
      await p.waitForSelector("#choices", { state: "hidden" });
      assert.equal(await p.innerText(".timer"), "37:00");
      assert.equal(await p.inputValue("[name=duration]"), "37");
      await pick("duration", "25");
      await click("go:0");
      await pick("window", "60");
      await click("planToday");
      await pick("category", "work");
      await p.fill("[name=search]", "zzz-404");
      await click("clearCatalogQuery");
      assert.equal(await p.inputValue("[name=search]"), "");
      assert.equal(await p.inputValue(".catalog select[name=category]"), "work");
      assert(await p.locator("[name=search]").evaluate((input) => document.activeElement === input));
      await p.fill("[name=search]", "zzz-404");
      await click("clearSearch");
      assert.equal(await p.inputValue("[name=search]"), "");
      await click("back");
      await click("go:0");
      const horizontalLayout = () =>
        p.evaluate(() =>
          ["main", ".hero", "nav"].map((selector) => {
            const rect = document
              .querySelector(selector)
              .getBoundingClientRect();
            return [rect.left, rect.width];
          }),
        );
      const initialLayout = await horizontalLayout();
      await p.locator(".hero-options").focus();
      await p.keyboard.press("Enter");
      assert(await p.locator("dialog[open]").isVisible());
      await snap("choose");
      assert.deepEqual(await horizontalLayout(), initialLayout);
      assert.equal(await p.locator("dialog button.close").count(), 0);
      assert(
        (await p.locator("dialog[open] .sheet-grip").boundingBox()).height >=
          44,
      );
      await p.keyboard.press("Escape");
      await p.waitForSelector("dialog[open]", { state: "hidden" });
      assert.deepEqual(await horizontalLayout(), initialLayout);
      assert(
        await p
          .locator(".hero-options")
          .evaluate((el) => document.activeElement === el),
      );
      await click("go:4");
      assert(!(await p.isVisible("#update")));
      assert.equal(await p.innerText("#error"), "");
      await snap("settings");
      await p.keyboard.press("Escape");
      await p.waitForSelector("nav:visible");
      await click("go:4");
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
      await pick("window", "30", "#preferences");
      assert.equal(await p.inputValue("[name=dayEnd]"), "22:30");
      await p.fill("[name=dayEnd]", "23:00");
      await pick("window", "60", "#preferences");
      await click("language:" + (locale === "ru-RU" ? "en" : "ru"));
      assert.equal(
        await p.getAttribute("html", "lang"),
        locale === "ru-RU" ? "en" : "ru",
      );
      await click("language:auto");
      await click("checkUpdate");
      await p.waitForSelector("[data-action=checkUpdate]:enabled");
      await click("routines");
      await snap("routines");
      await click("cycle:1");
      assert.match(await p.innerText(".choose-routine"), /50 \/ 10/);
      await click("routines");
      await p.fill("#cycle-form [name=work]", "37");
      await p.fill("#cycle-form [name=rest]", "8");
      await p.click("#cycle-form .primary");
      assert.match(await p.innerText(".choose-routine"), /37 \/ 8/);
      await click("routines");
      await click("editCycle:3");
      await p.fill("#cycle-form [name=rest]", "12");
      await p.click("#cycle-form .primary");
      assert.match(await p.innerText(".choose-routine"), /37 \/ 12/);
      await click("routines");
      assert.equal(await p.locator(".cycle-row").count(), 4);
      await click("removeCycle:3");
      assert.match(await p.innerText(".choose-routine"), /25 \/ 5/);
      await p.check("[name=accent]");
      await snap("styles");
      await p.uncheck("[name=accent]");
      assert.equal(await p.getAttribute("html", "data-appearance"), "classic");
      await click("return");
      assert.equal(await p.locator("nav button span").count(), 0);
      assert((await p.locator("nav button").evaluateAll((buttons) => buttons.every((button) => !!button.getAttribute("aria-label")))));
      await snap("classic");
      await click("go:4");
      await p.check("[name=accent]");
      await click("return");
      await click("go:0");
      await click("newGoal");
      await snap("new-goal");
      await p.click("#goal [data-step='5']");
      assert.equal(await p.inputValue("#goal [name=target]"), "35");
      await p.click("#goal [data-step='-5']");
      await p.click("#goal [data-picker=activity]");
      await snap("goal-activities");
      await p.click("#choices [data-action=closeChoices]");
      assert.equal(await p.inputValue("#goal [name=target]"), "30");
      await pick("activity", "rest1", "#goal");
      await snap("selected-goal");
      assert(
        await p
          .locator("#goal [data-picker]")
          .evaluate(
            (el) =>
              document.activeElement === el &&
              getComputedStyle(el).outlineStyle === "none",
          ),
      );
      await p.click("#goal .primary");
      await click("choose");
      await click("cancel");
      await click("go:1");
      await snap("planner");
      await contrast(p, [".weekstrip .primary"]);
      await click("date:5");
      await click("date:today");
      await click("quickAdd");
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
      await click("cancel");
      await p.click(".entry");
      await p.locator('[data-action^="schedule:"]').click();
      await p.fill("[name=time]", "10:30");
      await p.click("#schedule button");
      await click("quickAdd");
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
      await click("cancel");
      await click("go:0");
      await p.locator(".entry").last().click();
      await p.locator('[data-action^="remove:"]').click();
      await click("cancel");
      assert.equal(await p.locator(".entry").count(), 2);
      await click("checkHabit:rest1");
      assert.match(await p.innerText(".goal strong"), /^0 /);
      await click("choose");
      await click("outside");
      await click("begin:rest1");
      await p.click('dialog [data-action^="watch:"]');
      await p.clock.fastForward(120000);
      await click("finish");
      assert.equal(await p.locator(".entry").count(), 2);
      await p.locator(".entry").last().click();
      await p.locator('[data-action^="log:"]').click();
      await p.fill("#log input", "12");
      await p.click("#log .primary");
      assert.deepEqual(await p.locator(".metrics strong").allTextContents(), [
        "2",
        "0",
        "14",
      ]);
      assert.match(await p.innerText(".goal strong"), /^14 /);
      await p.clock.fastForward(28 * 60000);
      await click("go:0");
      await p.click(".hero .primary");
      await p.click('dialog [data-action^="watch:"]');
      await p.clock.fastForward(60000);
      await click("finish");
      await click("go:2");
      await snap("focus");
      await (await focusPicker("duration")).click();
      await snap("durations");
      assert.equal(await p.locator("#choices [data-index]").count(), 0);
      await p.fill("#custom-minutes", "90");
      await p.click(".custom-time .primary");
      assert.equal(await p.innerText(".timer"), "90:00");
      await p.waitForSelector("#choices", { state: "hidden" });
      await click("newTask");
      await snap("task-editor");
      await p.fill("#task input", "Reading");
      await p.click("#task button");
      await click("newTask");
      await p.fill("#task input", "Editing");
      await p.click("#task button");
      await (await focusPicker("taskId")).click();
      await snap("tasks");
      await p.locator("#choices [data-index='1']").click();
      assert.equal(await p.innerText(".focus h2"), "Reading");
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
        "4",
        "1",
        "16",
      ]);
      await click("go:3");
      await click("report:56");
      assert.equal(await p.locator(".chart div").count(), 56);
      await click("go:0");
      await click("report:30");
      await snap("progress");
      const slider = p.locator("[name=inspectDay]");
      await slider.press("Home");
      assert.equal(await slider.inputValue(), "0");
      assert.equal(
        await p.innerText(".day-readout"),
        await p.getAttribute(".chart div:first-child", "aria-label"),
      );
      await slider.tap({ position: { x: 120, y: 62 } });
      assert(
        Number(await slider.inputValue()) > 0 &&
          Number(await slider.inputValue()) < 29,
      );
      await slider.press("End");
      assert.equal(await slider.inputValue(), "29");
      assert.equal(await p.locator("main > .history").count(), 0);
      assert((await p.locator("#progress-day-detail .day-activities li").count()) > 0);
      assert.equal(await slider.getAttribute("aria-controls"), "progress-day-detail");
      const todayDetail = await p.innerText("#progress-day-detail");
      await click("reportPeriod");
      await click("range:1");
      assert(!(await slider.isVisible()));
      assert.equal(await p.innerText("#progress-day-detail"), todayDetail);
      await click("reportPeriod");
      await click("range:30");
      assert.equal(await slider.inputValue(), "29");
      await snap("day-selection");
      await click("go:0");
      await click("go:4");
      await click("theme:systemMode");
      await click("return");
      for (const colorScheme of ["dark", "light"]) {
        await p.emulateMedia({ colorScheme });
        for (const width of [320, 390, 430, 768, 1280]) {
          await p.setViewportSize({ width, height: 844 });
          for (let i = 0; i < 6; i++) {
            if (i === 4) await click("go:0");
            await click(i === 5 ? "actions" : "go:" + i);
            assert.equal(
              await p.locator('header [data-action="go:4"]').count(),
              0,
            );
            assert(
              await p.evaluate(
                () => document.documentElement.scrollWidth <= innerWidth,
              ),
              [engine, locale, width, i].join(" "),
            );
            if ([320, 390, 1280].includes(width) && i === 5)
              await snap(colorScheme + "-more-" + width);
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
        if (page === 4) await click("go:0");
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
                ".home-queue",
                "nav",
              ].map((key) => {
                const box = document.querySelector(key).getBoundingClientRect();
                return [key, [box.width, box.height]];
              }),
            ),
          ),
        );
        await click("go:4");
        await click("theme:lightMode");
        await click("return");
        await click("go:0");
        await snap("history-light");
        await contrast(p, [".gain"]);
        await click("go:4");
        await click("theme:darkMode");
        await click("return");
        await click("go:0");
        assert.equal(await p.locator(".cells .logged").count(), 1);
        assert.equal(await p.locator(".metrics .gain").count(), 3);
        await contrast(p, [".gain"]);
        await click("go:3");
        await click("report:7");
        await snap("week");
        await p.setViewportSize({ width: 320, height: 660 });
        await p
          .locator(".trends")
          .evaluate((el) => el.scrollIntoView({ block: "center" }));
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
        await p.click("#log .primary");
        await click("go:0");
        assert.deepEqual(await p.locator(".metrics strong").allTextContents(), [
          "4",
          "75",
          "120",
        ]);
        await p.click(".hero .primary");
        await p.click('dialog [data-action^="watch:"]');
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
