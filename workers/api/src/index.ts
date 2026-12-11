import { authenticate } from "./workos";

const BASE_PATH = "/api/v1";

export default {
  async fetch(request, env): Promise<Response> {
    const { pathname } = new URL(request.url);

    if (pathname === `${BASE_PATH}/me`) {
      if (request.method !== "GET") return Response.json({ error: "method_not_allowed" }, { status: 405, headers: { Allow: "GET" } });
      const userId = await authenticate(request, env.WORKOS_CLIENT_ID);
      if (!userId) return Response.json({ error: "unauthorized" }, { status: 401, headers: { "WWW-Authenticate": "Bearer" } });
      return Response.json({ user_id: userId });
    }

    return Response.json({ error: "not_found" }, { status: 404 });
  },
} satisfies ExportedHandler<Env>;
