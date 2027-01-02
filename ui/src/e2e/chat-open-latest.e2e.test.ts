import type { Locator, Page } from "playwright";
import { expect, it } from "vitest";
import { installMockGateway } from "../test-helpers/control-ui-e2e.ts";
import { waitForTranscriptScrollIdle } from "./chat-flow.test-support.ts";
import { createControlUiE2eSuite } from "./control-ui-e2e-suite.test-support.ts";

const suite = createControlUiE2eSuite({ name: "Opening a chat shows its newest message" });
const A = "agent:main:dashboard:long-a";
const B = "agent:main:dashboard:long-b";
const C = "agent:main:dashboard:long-c";
const D = "agent:main:dashboard:long-d";
const E = "agent:main:dashboard:long-e";
const history = (name: string) => ({
  sessionId: `id-${name}`,
  messages: Array.from({ length: 80 }, (_, index) => ({
    role: index % 2 ? "assistant" : "user",
    content: `${name} ${index}. ${"One line of a long conversation that wraps. ".repeat(1 + ((index * 7) % 13))}`,
    timestamp: 1_800_000_000_000 + index * 1000,
    __openclaw: { id: `${name}-${index}`, seq: index },
  })),
});
const gateway = (page: Page, slow: readonly string[] = []) =>
  installMockGateway(page, {
    // Every early request for these chats waits, a prefetch from the sidebar too.
    deferredRequests: slow.flatMap((sessionKey) =>
      ["chat.startup", "chat.history"].flatMap((method) =>
        Array.from({ length: 4 }, () => ({ method, match: { sessionKey } })),
      ),
    ),
    sessionKey: A,
    sessionTranscripts: Object.fromEntries(
      [A, B, C, D, E].map((key) => [key, history(key.split(":").at(-1)!)]),
    ),
  });
const thread = (page: Page): Locator => page.locator(".chat-pane-cache__pane--active .chat-thread");
const below = (page: Page) =>
  thread(page).evaluate((e) => Math.round(e.scrollHeight - e.scrollTop - e.clientHeight));
const go = (page: Page, to: string) =>
  page.evaluate(
    (path) =>
      window.dispatchEvent(
        new CustomEvent("openclaw:native-navigate", { cancelable: true, detail: { path } }),
      ),
    to,
  );
const open = (page: Page, key: string) => go(page, `/chat/${key.split(":").slice(1).join("/")}`);
/** Every painted frame from now on: how far below the reader the end of that chat is. */
const watchFar = (page: Page, name: string) =>
  page.evaluate((text) => {
    const seen: number[] = [];
    (window as unknown as { far: number[] }).far = seen;
    const look = () => {
      const e = document.querySelector<HTMLElement>(".chat-pane-cache__pane--active .chat-thread");
      const inner = e?.querySelector(".chat-thread-inner");
      if (
        e &&
        inner &&
        e.textContent?.includes(text) &&
        getComputedStyle(inner).visibility === "visible"
      ) {
        seen.push(e.scrollHeight - e.scrollTop - e.clientHeight);
      }
      // After this frame's own callbacks: what is about to be painted.
      requestAnimationFrame(() => queueMicrotask(look));
    };
    look();
  }, name);
const far = (page: Page) => page.evaluate(() => (window as unknown as { far: number[] }).far);
async function atLatest(page: Page, name: string) {
  await expect
    .poll(() => thread(page).getByText(`${name} 79.`).count(), { timeout: 8000, message: name })
    .toBe(1);
  await waitForTranscriptScrollIdle(thread(page));
  await expect.poll(() => below(page)).toBeLessThanOrEqual(8);
}
async function readOld(page: Page, top: number) {
  await thread(page).hover();
  for (let step = 0; step < 60; step++) {
    if ((await thread(page).evaluate((e) => e.scrollTop)) <= top) {
      break;
    }
    await page.mouse.wheel(0, -900);
    await page.waitForTimeout(30);
  }
  await waitForTranscriptScrollIdle(thread(page));
  expect(await below(page)).toBeGreaterThan(500);
}
const withPage = (run: (page: Page) => Promise<void>) =>
  suite.withPage(
    { viewport: { width: 1400, height: 900 }, serviceWorkers: "block", locale: "en-US" },
    async ({ page }) => run(page),
  );

suite.define(() => {
  it("opens, switches and reopens at the newest message, and older ones stay readable", async () => {
    await withPage(async (page) => {
      await gateway(page);
      await page.goto(`${suite.server.baseUrl.replace(/\/$/, "")}/chat/main/dashboard/long-a`);
      await atLatest(page, "long-a");
      await readOld(page, 2000);
      await open(page, B);
      await atLatest(page, "long-b");
      await readOld(page, 0);
      await open(page, A);
      await atLatest(page, "long-a");
      await open(page, B);
      await atLatest(page, "long-b");
      await readOld(page, 2000);
    });
  });

  it("leaves a reader alone: window size, sidebar and a new reply do not move them", async () => {
    await withPage(async (page) => {
      const mock = await gateway(page);
      await page.goto(`${suite.server.baseUrl.replace(/\/$/, "")}/chat/main/dashboard/long-a`);
      await atLatest(page, "long-a");
      await readOld(page, 3000);
      for (const width of [1000, 700, 1400]) {
        await page.setViewportSize({ width, height: 900 });
        await waitForTranscriptScrollIdle(thread(page));
        expect(await below(page), `width ${width}`).toBeGreaterThan(500);
      }
      await page.keyboard.press("Meta+b");
      await waitForTranscriptScrollIdle(thread(page));
      expect(await below(page), "sidebar").toBeGreaterThan(500);
      await mock.emitGatewayEvent("chat", {
        runId: "r1",
        sessionKey: A,
        state: "final",
        message: { role: "assistant", content: "A new reply", timestamp: 1_800_000_200_000 },
      });
      await page.waitForTimeout(500);
      await waitForTranscriptScrollIdle(thread(page));
      expect(await below(page), "new reply").toBeGreaterThan(500);
    });
  });

  it("lands at the newest message when the history is slow, and never shows an older place first", async () => {
    await withPage(async (page) => {
      const methods = ["chat.startup", "chat.history"];
      const mock = await gateway(page, [A, B]);
      await page.goto(`${suite.server.baseUrl.replace(/\/$/, "")}/chat/main/dashboard/long-a`);
      const answer = async (name: string) => {
        const sessionKey = name === "long-a" ? A : B;
        const all = await Promise.allSettled(
          methods.map((method) =>
            mock.resolveDeferred(method, history(name), { match: { sessionKey } }),
          ),
        );
        expect(
          all.some((r) => r.status === "fulfilled"),
          name,
        ).toBe(true);
      };
      await page.waitForTimeout(1500);
      await answer("long-a");
      await atLatest(page, "long-a");
      await readOld(page, 2000);
      await open(page, B);
      await watchFar(page, "long-b");
      await page.waitForTimeout(1500);
      expect(await thread(page).getByText("long-b 79.").count(), "still loading").toBe(0);
      await answer("long-b");
      await atLatest(page, "long-b");
      const seen = await far(page);
      expect(seen.length).toBeGreaterThan(0);
      expect(Math.max(...seen)).toBeLessThanOrEqual(8);
    });
  });

  it("opens at the newest message after another page, after many chats, and keeps a link's target", async () => {
    await withPage(async (page) => {
      await gateway(page);
      const base = suite.server.baseUrl.replace(/\/$/, "");
      await page.goto(`${base}/chat/main/dashboard/long-a`);
      await atLatest(page, "long-a");
      await readOld(page, 2000);
      await go(page, "/sessions");
      await page.waitForTimeout(400);
      await open(page, A);
      await atLatest(page, "long-a");
      await readOld(page, 2000);
      // More chats than the page keeps: the first one is built anew.
      for (const key of [B, C, D, E]) {
        await open(page, key);
        await atLatest(page, key.split(":").at(-1)!);
      }
      await watchFar(page, "long-a");
      await open(page, A);
      await atLatest(page, "long-a");
      expect(Math.max(...(await far(page)))).toBeLessThanOrEqual(8);
      await open(page, B);
      await atLatest(page, "long-b");
      // A link to one message, fresh and again through the retained chat.
      await page.goto(`${base}/chat/main/dashboard/long-a?message=long-a-5`);
      await thread(page).getByText("long-a 5.").waitFor();
      await waitForTranscriptScrollIdle(thread(page));
      expect(await below(page)).toBeGreaterThan(500);
      await open(page, B);
      await atLatest(page, "long-b");
      await page.evaluate((to) => {
        history.pushState(null, "", to);
        window.dispatchEvent(new PopStateEvent("popstate"));
      }, `${base}/chat/main/dashboard/long-a?message=long-a-5`);
      await thread(page).getByText("long-a 5.").waitFor();
      await waitForTranscriptScrollIdle(thread(page));
      expect(await below(page)).toBeGreaterThan(500);
    });
  });
});
