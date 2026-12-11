import { env } from "cloudflare:workers";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { mockWorkos, otherKey, signToken } from "./testing";
import { authenticate } from "./workos";

const withAuth = (value?: string) => new Request("https://day30.build40for40.com/", { headers: value ? { Authorization: value } : {} });
const clientId = env.WORKOS_CLIENT_ID;

beforeEach(() => {
  mockWorkos();
});
afterEach(() => {
  vi.restoreAllMocks();
});

describe("authenticate", () => {
  it("returns the sub of a valid WorkOS access token", async () => {
    expect(await authenticate(withAuth(`Bearer ${await signToken({ sub: "user_alice" })}`), clientId)).toBe("user_alice");
  });

  it("rejects a missing or non-Bearer Authorization header", async () => {
    expect(await authenticate(withAuth(), clientId)).toBeNull();
    expect(await authenticate(withAuth(`Basic ${await signToken()}`), clientId)).toBeNull();
    expect(await authenticate(withAuth("Bearer not-a-jwt"), clientId)).toBeNull();
  });

  it("rejects an expired token", async () => {
    const expired = await signToken({ expiresAt: Math.floor(Date.now() / 1000) - 10 });
    expect(await authenticate(withAuth(`Bearer ${expired}`), clientId)).toBeNull();
  });

  it("rejects a token from another issuer", async () => {
    const token = await signToken({ issuer: "https://api.workos.com/user_management/client_someone_else" });
    expect(await authenticate(withAuth(`Bearer ${token}`), clientId)).toBeNull();
  });

  it("rejects a token signed by a key outside the JWKS", async () => {
    const token = await signToken({ key: await otherKey });
    expect(await authenticate(withAuth(`Bearer ${token}`), clientId)).toBeNull();
  });

  it("rejects a sub that isn't a WorkOS user id", async () => {
    const token = await signToken({ sub: "../admin" });
    expect(await authenticate(withAuth(`Bearer ${token}`), clientId)).toBeNull();
  });
});
