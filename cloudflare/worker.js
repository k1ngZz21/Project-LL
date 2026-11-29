// Runs only for requests that match no static file in backend/public and are
// not page loads: the web app's API calls. The app is built with
// LEARNLITE_API_BASE_URL=same-origin, so it calls this site; forwarding keeps
// the browser on one origin and avoids CORS.
export default {
  async fetch(request, env) {
    const origin = (env.LEARNLITE_API_ORIGIN || "").trim().replace(/\/+$/, "");
    if (!/^https:\/\/[^/]+$/.test(origin)) {
      return Response.json(
        {
          detail:
            "The LearnLite server is not configured for this site. Set LEARNLITE_API_ORIGIN " +
            "(the https address of the FastAPI server) in wrangler.jsonc or the Worker's variables.",
        },
        { status: 503 },
      );
    }

    const url = new URL(request.url);
    const target = new URL(url.pathname + url.search, origin);
    const forwarded = new Request(target, request);
    forwarded.headers.set("X-Forwarded-Host", url.host);
    forwarded.headers.set("X-Forwarded-Proto", url.protocol.replace(":", ""));
    const clientIp = request.headers.get("CF-Connecting-IP");
    if (clientIp) forwarded.headers.set("X-Forwarded-For", clientIp);
    return fetch(forwarded, { redirect: "manual" });
  },
};
