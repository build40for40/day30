import { exports } from "cloudflare:workers";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { mockWorkos, signToken } from "../testing";
import type { finishPlan } from "./plan";

const brief = "Show the difference between two camera angles for a maker filming alone.";
const draft = {
  format: "talking-head",
  reason: "A single prop lets you teach both angles at your desk.",
  open_loop: "Which angle shows how the clasp closes?",
  shots: [
    {
      title: "Two angles",
      direction: "Mid shot. Hold the clasp up to the camera.",
      spoken: "Two angles. Only one shows the clasp.",
      audio: "to_camera",
      transition: "open",
      cue: "Overlay TWO ANGLES as your hand rises.",
      duration_ms: 3500,
    },
    {
      title: "First angle",
      direction: "Tight crop from above. Close the clasp.",
      spoken: "From above, my thumb covers the click.",
      audio: "voiceover",
      transition: "cutaway",
      cue: "Cut as the thumb touches the clasp.",
      duration_ms: 2500,
    },
    {
      title: "Switch angle",
      direction: "Set your phone level with the end of the clasp.",
      spoken: "Move the phone down to see underneath.",
      audio: "to_camera",
      transition: "jump_cut",
      cue: "Cut on the word down.",
      duration_ms: 3500,
    },
    {
      title: "Hear the click",
      direction: "Close up from the side. Close the clasp again.",
      spoken: "",
      audio: "natural",
      transition: "match_cut",
      cue: "Match the hand entering and keep the click.",
      duration_ms: 2500,
    },
    {
      title: "Takeaway",
      direction: "Return to the mid shot and show the locked clasp.",
      spoken: "Shoot from the side to see it lock.",
      audio: "to_camera",
      transition: "cut",
      cue: "",
      duration_ms: 4000,
    },
  ],
};

const fromClaude = (value: unknown) => Response.json({
  stop_reason: "end_turn",
  content: [{ type: "text", text: JSON.stringify(value) }],
});

interface ProviderRequest {
  method: string;
  body: {
    system: string;
    output_config: { format: { type: string } };
    messages: { content: string }[];
  };
}

let outgoing: ProviderRequest[];
const provider = vi.fn(async (): Promise<Response> => fromClaude(draft));

beforeEach(() => {
  outgoing = [];
  provider.mockReset();
  provider.mockImplementation(async () => fromClaude(draft));
  mockWorkos(async (request) => {
    if (request.url !== "https://api.anthropic.com/v1/messages") throw new Error("Unexpected fetch");
    outgoing.push({ method: request.method, body: await request.json() });
    return provider();
  });
});
afterEach(() => vi.restoreAllMocks());

async function submit(body: unknown, user?: string) {
  const headers = new Headers({ "Content-Type": "application/json" });
  if (user) headers.set("Authorization", `Bearer ${await signToken({ sub: user })}`);
  return exports.default.fetch("https://day30.build40for40.com/api/v1/plan", {
    method: "POST",
    body: JSON.stringify(body),
    headers,
  });
}

describe("Format Scraper", () => {
  it("checks the method and WorkOS token before calling Claude", async () => {
    const get = await exports.default.fetch("https://day30.build40for40.com/api/v1/plan");
    expect(get.status).toBe(405);
    expect(get.headers.get("Allow")).toBe("POST");
    expect((await submit({ idea: brief })).status).toBe(401);
    expect(provider).not.toHaveBeenCalled();
  });

  it("rejects empty ideas, invalid formats and oversized requests before generation", async () => {
    const user = "user_invalidplan";
    expect((await submit({ idea: " " }, user)).status).toBe(400);
    expect((await submit({ idea: brief, format: "__proto__" }, user)).status).toBe(400);
    expect((await submit({ idea: "a".repeat(1501) }, user)).status).toBe(413);
    expect((await submit({ idea: "a".repeat(10_000) }, user)).status).toBe(413);
    expect(provider).not.toHaveBeenCalled();
  });

  it("matches a format in one request and derives continuous timecodes and the script", async () => {
    const response = await submit({ idea: `  ${brief}  ` }, "user_chooseplan");
    expect(response.status).toBe(200);
    expect(response.headers.get("Cache-Control")).toBe("no-store");
    const result = await response.json<ReturnType<typeof finishPlan>>();
    expect(result.format).toBe("talking-head");
    expect(result.hook).toBe(draft.shots[0].spoken);
    expect(result.open_loop).toBe(draft.open_loop);
    expect(result.script).toBe(draft.shots.map((shot) => shot.spoken).filter(Boolean).join("\n"));
    expect(result.shots.map((shot) => [shot.start_ms, shot.end_ms])).toEqual([
      [0, 3000], [3000, 5500], [5500, 9000], [9000, 11500], [11500, 15500],
    ]);
    expect(result.duration_ms).toBe(15500);
    expect(result.references.map((reference) => reference.id)).toEqual(["T01", "T02"]);
    expect(provider).toHaveBeenCalledTimes(1);
    const { method, body: payload } = outgoing[0];
    expect(method).toBe("POST");
    expect(payload.output_config.format.type).toBe("json_schema");
    expect(JSON.parse(payload.messages[0].content)).toEqual({ idea: brief, format: "auto" });
    expect(payload.system).toContain("day-in-the-life:");
  });

  it("honours the hybrid selection with just its shooting guidance", async () => {
    const format = "day-in-the-life-talking-head";
    provider.mockImplementationOnce(async () => fromClaude({ ...draft, format }));
    const response = await submit({ idea: brief, format }, "user_hybridplan");
    expect(response.status).toBe(200);
    expect(await response.json()).toMatchObject({
      format,
      references: [{ id: "D06" }, { id: "P24" }],
    });
    const { body: request } = outgoing[0];
    expect(request.system).toContain(`${format}:`);
    expect(request.system).not.toContain("personal-brand:");
  });

  it("returns a controlled error if the model changes the selection or opens two questions", async () => {
    const selected = await submit({ idea: brief, format: "day-in-the-life" }, "user_wrongplan");
    expect(selected.status).toBe(502);
    expect(await selected.json()).toEqual({ error: "invalid_plan" });

    provider.mockImplementationOnce(async () => fromClaude({ ...draft, open_loop: "Which angle? Will it work?" }));
    const extraLoop = await submit({ idea: brief }, "user_extraloop");
    expect(extraLoop.status).toBe(502);
    expect(await extraLoop.json()).toEqual({ error: "invalid_plan" });
  });

  it("handles provider limits and refusals without passing through the provider response", async () => {
    provider.mockImplementationOnce(async () => new Response("internal provider text", { status: 429 }));
    const busy = await submit({ idea: brief }, "user_busyplan");
    expect(busy.status).toBe(503);
    expect(await busy.json()).toEqual({ error: "planner_busy" });

    provider.mockImplementationOnce(async () => Response.json({ stop_reason: "refusal" }));
    const refused = await submit({ idea: brief }, "user_refusedplan");
    expect(refused.status).toBe(422);
    expect(await refused.json()).toEqual({ error: "idea_not_supported" });
  });

  it("limits repeated generation for one creator without blocking another", async () => {
    for (let i = 0; i < 6; i++) {
      expect((await submit({ idea: brief }, "user_repeatedplans")).status).toBe(200);
    }
    const limited = await submit({ idea: brief }, "user_repeatedplans");
    expect(limited.status).toBe(429);
    expect(limited.headers.get("Retry-After")).toBe("60");
    expect(provider).toHaveBeenCalledTimes(6);
    expect((await submit({ idea: brief }, "user_othercreator")).status).toBe(200);
  });
});
