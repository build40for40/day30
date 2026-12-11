import { planReel } from "./format-scraper/route";
import { formats } from "./formats";
import { authenticate } from "./workos";

const BASE_PATH = "/api/v1";

interface Route {
  method: "GET" | "POST";
  respond(request: Request, env: Env, userId: string): Response | Promise<Response>;
}

/** Every route is for a signed-in creator. */
const routes: Record<string, Route> = {
  "/me": { method: "GET", respond: (_request, _env, userId) => Response.json({ user_id: userId }) },
  "/formats": { method: "GET", respond: () => Response.json({ formats }) },
  "/plan": { method: "POST", respond: planReel },
};

export default {
  async fetch(request, env): Promise<Response> {
    const { pathname } = new URL(request.url);
    const route = pathname.startsWith(`${BASE_PATH}/`) ? routes[pathname.slice(BASE_PATH.length)] : undefined;
    if (!route) return Response.json({ error: "not_found" }, { status: 404 });

    if (request.method !== route.method) return Response.json({ error: "method_not_allowed" }, { status: 405, headers: { Allow: route.method } });
    const userId = await authenticate(request, env.WORKOS_CLIENT_ID);
    if (!userId) return Response.json({ error: "unauthorized" }, { status: 401, headers: { "WWW-Authenticate": "Bearer" } });
    return route.respond(request, env, userId);
  },
} satisfies ExportedHandler<Env>;
