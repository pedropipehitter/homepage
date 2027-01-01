// @vitest-environment jsdom

// Checks the parts of Kimai's API the widget relies on: addresses, query format,
// bearer token, and the fields it reads. The requests are the widget's own.
//
// By default they go to a local server that replays responses recorded from Kimai.
// Set KIMAI_CONTRACT_URL and KIMAI_CONTRACT_TOKEN to run the same checks against a
// real Kimai filled by .github/kimai/seed.sh.

import { createServer } from "node:http";

import { screen } from "@testing-library/react";
import { afterAll, afterEach, beforeAll, describe, expect, it, vi } from "vitest";

import { renderWithProviders } from "test-utils/render-with-providers";

const { getServiceWidget, useWidgetAPI } = vi.hoisted(() => ({
  getServiceWidget: vi.fn(),
  useWidgetAPI: vi.fn(),
}));

vi.mock("utils/logger", () => ({ default: () => ({ debug: vi.fn(), error: vi.fn(), warn: vi.fn() }) }));
vi.mock("utils/config/service-helpers", () => ({ default: getServiceWidget }));
vi.mock("utils/proxy/use-widget-api", () => ({ default: useWidgetAPI }));
vi.mock("widgets/widgets", async () => ({ default: { kimai: (await import("./widget")).default } }));

import credentialedProxyHandler from "utils/proxy/handlers/credentialed";

import Component from "./component";
import recorded from "./recorded-api.json";
import widget from "./widget";

const DATE_TIME = /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d$/;
let url = process.env.KIMAI_CONTRACT_URL;
let token = process.env.KIMAI_CONTRACT_TOKEN;
let server;

function replay(req, res) {
  const { pathname, searchParams } = new URL(req.url, "http://localhost");
  const reply = (status, body) => {
    res.writeHead(status, { "Content-Type": "application/json" });
    res.end(JSON.stringify(body));
  };
  if (req.headers.authorization !== `Bearer ${token}`) return reply(401, { message: "Unauthorized" });
  if (pathname === "/api/timesheets/active") return reply(200, recorded.active);
  if (pathname !== "/api/timesheets") return reply(404, { message: "Not found" });
  const begin = searchParams.get("begin");
  const end = searchParams.get("end");
  if (!DATE_TIME.test(begin) || !DATE_TIME.test(end)) return reply(400, { message: "Bad date" });
  return reply(
    200,
    recorded.timesheets.filter((e) => e.begin.slice(0, 19) >= begin && e.begin.slice(0, 19) <= end),
  );
}

// Sends one request the way the dashboard does: widget mapping, then proxy handler.
async function request(endpoint, params = {}, key = token) {
  getServiceWidget.mockResolvedValue({ type: "kimai", url, key });
  const { endpoint: path, params: allowed = [] } = widget.mappings[endpoint];
  const query = new URLSearchParams(allowed.filter((p) => params[p] !== undefined).map((p) => [p, params[p]]));
  const result = { status: 200, body: undefined };
  const res = {
    setHeader: () => res,
    status: (code) => {
      result.status = code;
      return res;
    },
    json: (body) => res.send(body),
    send: (body) => {
      result.body = body;
      return res;
    },
    end: () => res,
  };
  const fullPath = query.size ? `${path}?${query}` : path;
  await credentialedProxyHandler({ method: "GET", query: { group: "g", service: "s", endpoint: fullPath } }, res);
  if (Buffer.isBuffer(result.body)) result.body = JSON.parse(result.body.toString());
  return result;
}

describe(`widgets/kimai against ${url ? "a live Kimai" : `recorded Kimai ${recorded.kimai} responses`}`, () => {
  const service = { widget: { type: "kimai" } };

  beforeAll(async () => {
    if (url) return;
    token = "recorded-token";
    server = createServer(replay);
    await new Promise((resolve) => {
      server.listen(0, "127.0.0.1", resolve);
    });
    url = `http://127.0.0.1:${server.address().port}`;
  });
  afterAll(() => server?.close());
  afterEach(() => vi.useRealTimers());

  it("reads the right totals and running timer from the requests it makes", async () => {
    // A fixed Wednesday, matching the seeded entries, so the real date never matters.
    vi.useFakeTimers({ toFake: ["Date"], now: new Date(2026, 2, 4, 12, 0, 0) });

    useWidgetAPI.mockReturnValue({ data: undefined, error: undefined });
    const first = renderWithProviders(<Component service={service} />, { settings: { hideErrors: false } });
    const calls = useWidgetAPI.mock.calls.slice(0, 3);
    first.unmount();

    const answers = new Map();
    for (const [, endpoint, params] of calls) {
      const { status, body } = await request(endpoint, params);
      expect(status, `${endpoint} ${JSON.stringify(body)}`).toBe(200);
      answers.set(JSON.stringify([endpoint, params]), body);
    }

    useWidgetAPI.mockImplementation((_, endpoint, params) => ({
      data: answers.get(JSON.stringify([endpoint, params])),
      error: undefined,
    }));
    renderWithProviders(<Component service={service} />, { settings: { hideErrors: false } });

    expect(screen.getByText(/Contract project/)).toBeInTheDocument();
    expect(screen.getByText("1h 30m")).toBeInTheDocument(); // Wednesday
    expect(screen.getByText("3h 30m")).toBeInTheDocument(); // Monday and Wednesday, not Sunday
  });

  it("is refused without a valid token", async () => {
    expect((await request("active", {}, "wrong-token")).status).toBe(401);
  });
});
