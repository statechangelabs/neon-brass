// Serves the two files of the web build that are too big for Cloudflare Pages (25 MiB per
// file): the engine (index.wasm) and the game data (index.pck). They live in R2 under keys
// named by their content hash; scripts/web_bundle.sh writes generated/build.js with the keys
// of this deployment, so every deployment (production or preview) serves its own build.
// web/game/_routes.json sends these two paths here; Pages serves everything else.
// Not deployed since the landing page replaced the browser game at the site root (#66):
// scripts/web_deploy.sh --game puts it back (docs/web.md).
import { BUILD } from "../generated/build.js";

export const onRequestGet = (context) => serve(context, false);
export const onRequestHead = (context) => serve(context, true);

async function serve({ request, env }, headOnly) {
	const name = new URL(request.url).pathname.slice(1);
	const file = BUILD[name];
	if (!file) {
		return new Response("Not found", { status: 404 });
	}
	// The path stays /index.wasm across deployments, so browsers revalidate; the ETag is the
	// content hash, so an unchanged file costs a 304 and no R2 read.
	const etag = `"${file.key}"`;
	const headers = new Headers({
		"Content-Type": file.type,
		"ETag": etag,
		"Cache-Control": "public, max-age=0, must-revalidate",
	});
	if (request.headers.get("If-None-Match") === etag) {
		return new Response(null, { status: 304, headers });
	}
	const obj = headOnly ? await env.BUILDS.head(file.key) : await env.BUILDS.get(file.key);
	if (obj === null) {
		return new Response(`Build file ${file.key} is missing from R2.`, { status: 502 });
	}
	if (headOnly) {
		if (file.encoding) headers.set("Content-Encoding", file.encoding);
		return new Response(null, { headers });
	}
	if (file.encoding) {
		// Stored compressed: pass the bytes through as they are. Cloudflare decompresses for
		// the rare client that does not accept this encoding.
		headers.set("Content-Encoding", file.encoding);
		return new Response(obj.body, { headers, encodeBody: "manual" });
	}
	return new Response(obj.body, { headers });
}
