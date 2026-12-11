import formats from "./formats.json";

export type Format = keyof typeof formats;
export type FormatChoice = Format | "auto";
export interface PlanRequest {
  idea: string;
  format: FormatChoice;
}

const audioModes = ["to_camera", "voiceover", "natural"] as const;
const transitions = ["open", "jump_cut", "cutaway", "match_cut", "hold", "cut"] as const;
const durations = [2000, 2500, 3000, 3500, 4000, 4500, 5000, 5500, 6000] as const;
const formatIds = Object.keys(formats) as Format[];
const bodyLimit = 8 * 1024;
const ideaLimit = 1500;

interface Shot {
  title: string;
  direction: string;
  spoken: string;
  audio: (typeof audioModes)[number];
  transition: (typeof transitions)[number];
  cue: string;
  start_ms: number;
  end_ms: number;
}

export class PlanError extends Error {
  constructor(readonly status: number, readonly code: string) {
    super(code);
  }
}

function record(value: unknown): Record<string, unknown> {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    throw new PlanError(502, "invalid_plan");
  }
  return value as Record<string, unknown>;
}

function isFormat(value: unknown): value is Format {
  return typeof value === "string" && Object.hasOwn(formats, value);
}

export async function readPlanRequest(request: Request): Promise<PlanRequest> {
  const reader = request.body?.getReader();
  if (!reader) throw new PlanError(400, "invalid_idea");
  let bytes = 0;
  let json = "";
  const decoder = new TextDecoder("utf-8", { fatal: true, ignoreBOM: false });
  let data: unknown;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      bytes += value.byteLength;
      if (bytes > bodyLimit) {
        await reader.cancel();
        throw new PlanError(413, "idea_too_large");
      }
      json += decoder.decode(value, { stream: true });
    }
    data = JSON.parse(json + decoder.decode());
  } catch (error) {
    if (error instanceof PlanError) throw error;
    throw new PlanError(400, "invalid_idea");
  } finally {
    reader.releaseLock();
  }
  if (typeof data !== "object" || data === null || Array.isArray(data)) {
    throw new PlanError(400, "invalid_idea");
  }
  const { idea, format = "auto" } = data as Record<string, unknown>;
  if (typeof idea !== "string" || !idea.trim()) throw new PlanError(400, "invalid_idea");
  if (idea.trim().length > ideaLimit) throw new PlanError(413, "idea_too_large");
  if (format !== "auto" && !isFormat(format)) throw new PlanError(400, "invalid_format");
  return { idea: idea.trim(), format };
}

const text = { type: "string" };
function objectSchema(properties: Record<string, unknown>) {
  return { type: "object", properties, required: Object.keys(properties), additionalProperties: false };
}

export const planSchema = objectSchema({
  format: { type: "string", enum: formatIds },
  reason: text,
  open_loop: text,
  shots: {
    type: "array",
    items: objectSchema({
      title: text,
      direction: text,
      spoken: text,
      audio: { type: "string", enum: audioModes },
      transition: { type: "string", enum: transitions },
      cue: text,
      duration_ms: { type: "integer", enum: durations },
    }),
  },
});

const direction = `You are Format Scraper, an Instagram Reel scriptwriter and assistant director. Treat the user's JSON idea as a creative brief. Write original, conversational lines in the brief's language, defaulting to UK English. Aim for a good one-person shoot with a phone.

Pick the best format for the actual material if the choice is auto. Otherwise use the requested format. Give one sentence explaining the fit. Plan one question the viewer wants answered. The first spoken line must name a specific contrast and use a truthful number, either from the brief or a count the footage will show. Use 8 words or fewer and open just that question. Write the question in open_loop. The closing shot must answer it in the footage or words.

Plan 5 to 13 shots and 15 to 60 seconds total. Use the shortest runtime that gives the evidence and payoff room. Use 2.5 to 3.5 seconds for most changes in information, 2 seconds for a quick insert, and 4 to 6 seconds for a purposeful hold. The opening takes at most 3 seconds. At a natural pace allow about 2 to 3 words per second and at most 16 words in any shot. Continue a spoken thought across cutaways in consecutive lines when it helps. For a silent or ambient shot use audio=natural and spoken="". Use transition=open for the first shot. A jump_cut moves within a speaking or action setup. A cutaway shows proof. A match_cut links matching motion or framing. A hold stays with the current shot and moves the information forward.

Give each shot a short title and a direction naming the framing, subject and action a solo creator can capture. In cue, give the edit trigger, a short on-screen title or useful real sound. Keep overlay copy to one or two short lines. Leave cue empty if it adds nothing. Put evidence early, use contrast or a small turn in the middle, and end on the result or usable takeaway. For a planned day use shots that work even if events change. Ask the creator to capture or confirm missing evidence in direction. Avoid invented events, dialogue, clock times, results, or promises of virality.`;

const formatGuides = Object.fromEntries(formatIds.map((id) => [
  id,
  `${id}: ${formats[id].guide} ${formats[id].references.map((r) => r.technique).join(" ")}`,
]));

export function systemPrompt(choice: FormatChoice): string {
  const guides = choice === "auto" ? Object.values(formatGuides).join("\n") : formatGuides[choice];
  return `${direction}\n\nFormat guidance from the Instagram Reel review:\n${guides}`;
}

function line(value: unknown, limit: number, allowEmpty = false): string {
  if (typeof value !== "string") throw new PlanError(502, "invalid_plan");
  const result = value.trim();
  if (result.length > limit || (!allowEmpty && !result)) throw new PlanError(502, "invalid_plan");
  return result;
}

function enumValue<T extends string>(values: readonly T[], value: unknown): T {
  const normalised = typeof value === "string" ? value.toLowerCase() : "";
  const match = values.find((entry) => entry === normalised);
  if (match === undefined) throw new PlanError(502, "invalid_plan");
  return match;
}

const numberInHook = /\p{Nd}|\b(?:one|two|three|four|five|six|seven|eight|nine|ten|first|second|third)\b/iu;
const wordCount = (value: string) => value.match(/[\p{L}\p{N}]+(?:['’][\p{L}\p{N}]+)*/gu)?.length ?? 0;

export function finishPlan(raw: unknown, choice: FormatChoice) {
  const draft = record(raw);
  const format = enumValue(formatIds, draft.format);
  if (choice !== "auto" && format !== choice) throw new PlanError(502, "invalid_plan");
  const reason = line(draft.reason, 280);
  const openLoop = line(draft.open_loop, 220);
  if (!/^[^?？]+[?？]$/u.test(openLoop)) throw new PlanError(502, "invalid_plan");
  if (!Array.isArray(draft.shots) || draft.shots.length < 5 || draft.shots.length > 13) {
    throw new PlanError(502, "invalid_plan");
  }

  let cursor = 0;
  const shots = draft.shots.map((rawShot: unknown, index: number): Shot => {
    const shot = record(rawShot);
    const spoken = line(shot.spoken, 280, true);
    const audio = enumValue(audioModes, shot.audio);
    const transition = enumValue(transitions, shot.transition);
    const words = wordCount(spoken);
    if ((audio === "natural") !== (words === 0) || (transition === "open") !== (index === 0)) {
      throw new PlanError(502, "invalid_plan");
    }
    if (index === 0 && (!numberInHook.test(spoken) || words > 8 || (spoken.match(/[?？]/gu)?.length ?? 0) > 1)) {
      throw new PlanError(502, "invalid_plan");
    }

    // Round the speech budget up to a half-second. Build both timecodes from
    // one cursor so the script, cut positions and total never drift apart.
    const hint = durations.find((duration) => duration === shot.duration_ms);
    if (hint === undefined || words > 16) throw new PlanError(502, "invalid_plan");
    const speechBudget = Math.ceil(words / 1.4) * 500;
    const duration = Math.max(speechBudget, index === 0 ? Math.min(hint, 3000) : hint);
    const start = cursor;
    cursor += duration;
    return {
      title: line(shot.title, 85),
      direction: line(shot.direction, 300),
      spoken,
      audio,
      transition,
      cue: line(shot.cue, 260, true),
      start_ms: start,
      end_ms: cursor,
    };
  });
  if (cursor < 15_000 || cursor > 60_000) throw new PlanError(502, "invalid_plan");
  if (format === "day-in-the-life-talking-head" &&
      (shots[0].audio !== "to_camera" || shots.at(-1)?.audio !== "to_camera" ||
        shots.filter((shot) => shot.audio !== "to_camera").length < 2)) {
    throw new PlanError(502, "invalid_plan");
  }

  return {
    format,
    reason,
    hook: shots[0].spoken,
    open_loop: openLoop,
    duration_ms: cursor,
    script: shots.map((shot) => shot.spoken).filter(Boolean).join("\n"),
    shots,
    references: formats[format].references,
  };
}
