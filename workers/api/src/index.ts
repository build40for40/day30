import { formats } from "./formats";
import { authenticate } from "./workos";

const BASE_PATH = "/api/v1";

type Route = (userId: string) => Response;

/** Every route is a GET for a signed-in creator. */
const routes: Record<string, Route> = {
  "/me": (userId) => Response.json({ user_id: userId }),
  "/formats": () => Response.json({ formats }),
};

export default {
  async fetch(request, env): Promise<Response> {
    const { pathname } = new URL(request.url);
    const route = pathname.startsWith(`${BASE_PATH}/`) ? routes[pathname.slice(BASE_PATH.length)] : undefined;
    if (!route) return Response.json({ error: "not_found" }, { status: 404 });

    if (request.method !== "GET") return Response.json({ error: "method_not_allowed" }, { status: 405, headers: { Allow: "GET" } });
    const userId = await authenticate(request, env.WORKOS_CLIENT_ID);
    if (!userId) return Response.json({ error: "unauthorized" }, { status: 401, headers: { "WWW-Authenticate": "Bearer" } });
    return route(userId);
  },
} satisfies ExportedHandler<Env>;
