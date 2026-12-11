import { exports } from "cloudflare:workers";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import type { Format } from "./formats";
import { mockWorkos, signToken } from "./testing";

const call = (path: string, init?: RequestInit) => exports.default.fetch(`https://day30.build40for40.com${path}`, init);
const signedIn = async (sub = "user_alice") => ({ headers: { Authorization: `Bearer ${await signToken({ sub })}` } });

beforeEach(() => {
  mockWorkos();
});
afterEach(() => {
  vi.restoreAllMocks();
});

describe("api", () => {
  it("tells a signed-in creator who they are on GET /me", async () => {
    const response = await call("/api/v1/me", await signedIn("user_alice"));
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ user_id: "user_alice" });
  });

  it("refuses /me without a valid token", async () => {
    const response = await call("/api/v1/me");
    expect(response.status).toBe(401);
    expect(response.headers.get("WWW-Authenticate")).toBe("Bearer");
    expect((await call("/api/v1/me", { headers: { Authorization: "Bearer nope" } })).status).toBe(401);
  });

  it("only allows GET on /me", async () => {
    const response = await call("/api/v1/me", { method: "POST" });
    expect(response.status).toBe(405);
    expect(response.headers.get("Allow")).toBe("GET");
  });

  it("serves the formats to a signed-in creator on GET /formats", async () => {
    const response = await call("/api/v1/formats", await signedIn());
    expect(response.status).toBe(200);
    const { formats } = await response.json<{ formats: Format[] }>();
    expect(formats.map((format) => format.id)).toEqual(["day-in-the-life", "voice-over", "talking-head"]);
  });

  it("refuses /formats without a valid token, and anything but GET", async () => {
    expect((await call("/api/v1/formats")).status).toBe(401);
    expect((await call("/api/v1/formats", { method: "POST" })).status).toBe(405);
  });

  it("404s anything else", async () => {
    expect((await call("/api/v1/nope")).status).toBe(404);
    expect((await call("/")).status).toBe(404);
  });
});
