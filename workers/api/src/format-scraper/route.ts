import { finishPlan, PlanError, planSchema, readPlanRequest, systemPrompt, type PlanRequest } from "./plan";

const claudeUrl = "https://api.anthropic.com/v1/messages";
const modelId = "claude-haiku-5-5";
const responseHeaders = { "Cache-Control": "no-store" };

async function generatePlan(input: PlanRequest, key: string) {
  const signal = AbortSignal.timeout(40_000);
  try {
    const response = await fetch(claudeUrl, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "anthropic-version": "2023-06-01",
        "x-api-key": key,
      },
      body: JSON.stringify({
        model: modelId,
        max_tokens: 3000,
        system: systemPrompt(input.format),
        messages: [{ role: "user", content: JSON.stringify(input) }],
        output_config: { effort: "low", format: { type: "json_schema", schema: planSchema } },
      }),
      signal,
    });
    if (!response.ok) {
      await response.body?.cancel();
      if (response.status === 429 || response.status >= 500) throw new PlanError(503, "planner_busy");
      throw new PlanError(502, "planner_unavailable");
    }
    const message = await response.json<{ stop_reason?: string; content?: { type: string; text?: string }[] }>();
    if (message.stop_reason === "refusal") throw new PlanError(422, "idea_not_supported");
    const text = message.content?.filter((block) => block.type === "text").map((block) => block.text).join("");
    if (message.stop_reason !== "end_turn" || !text) throw new PlanError(502, "invalid_plan");
    return finishPlan(JSON.parse(text), input.format);
  } catch (error) {
    if (error instanceof PlanError) throw error;
    if (signal.aborted) throw new PlanError(504, "planner_timeout");
    if (error instanceof SyntaxError) throw new PlanError(502, "invalid_plan");
    throw new PlanError(502, "planner_unavailable");
  }
}

export async function planReel(request: Request, env: Env, userId: string): Promise<Response> {
  try {
    const input = await readPlanRequest(request);
    if (!env.ANTHROPIC_API_KEY?.trim()) throw new PlanError(503, "planner_unavailable");
    const { success } = await env.FORMAT_PLAN_LIMIT.limit({ key: `reel-plan:${userId}` });
    if (!success) {
      return Response.json({ error: "too_many_plans" }, {
        status: 429,
        headers: { ...responseHeaders, "Retry-After": "60" },
      });
    }
    return Response.json(await generatePlan(input, env.ANTHROPIC_API_KEY), { headers: responseHeaders });
  } catch (error) {
    if (!(error instanceof PlanError)) throw error;
    return Response.json({ error: error.code }, { status: error.status, headers: responseHeaders });
  }
}
