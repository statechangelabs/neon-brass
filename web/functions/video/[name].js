// The landing page's fight clip, with byte ranges (#66). Pages answers a Range request for a
// static file with the whole file and status 200, and Safari on iPhone and iPad plays video
// only from a server that answers ranges with 206. This reads the clip from the site's own
// static files (env.ASSETS) and returns the requested bytes. web/site/_routes.json sends
// /video/* here; the clips are 0.8 and 2 MB, so holding one in memory is fine.

const HEADERS = {
	"Content-Type": "video/mp4",
	"Accept-Ranges": "bytes",
	"Cache-Control": "public, max-age=604800",
	"X-Content-Type-Options": "nosniff",
};

export const onRequestGet = (context) => serve(context, false);
export const onRequestHead = (context) => serve(context, true);

async function serve({ request, env }, headOnly) {
	const url = new URL(request.url);
	if (!url.pathname.endsWith(".mp4")) {
		return env.ASSETS.fetch(request);
	}
	// Ask for the whole file, without the visitor's Range or conditional headers.
	const asset = await env.ASSETS.fetch(new Request(url.toString()));
	if (asset.status !== 200) {
		return asset;
	}
	const headers = new Headers(HEADERS);
	const etag = asset.headers.get("ETag");
	if (etag) {
		headers.set("ETag", etag);
	}
	// One range is all a video element asks for; anything else gets the whole file.
	const m = /^bytes=(\d*)-(\d*)$/.exec((request.headers.get("Range") || "").trim());
	if (!m || (m[1] === "" && m[2] === "")) {
		if (etag && request.headers.get("If-None-Match") === etag) {
			return new Response(null, { status: 304, headers });
		}
		const length = asset.headers.get("Content-Length");
		if (length) headers.set("Content-Length", length);
		return new Response(headOnly ? null : asset.body, { status: 200, headers });
	}
	const body = await asset.arrayBuffer();
	const size = body.byteLength;
	let start;
	let end;
	if (m[1] !== "") {
		start = Number(m[1]);
		end = m[2] === "" ? size - 1 : Math.min(Number(m[2]), size - 1);
	} else {
		start = Math.max(0, size - Number(m[2]));
		end = size - 1;
	}
	if (start >= size || start > end) {
		headers.set("Content-Range", `bytes */${size}`);
		return new Response(null, { status: 416, headers });
	}
	headers.set("Content-Range", `bytes ${start}-${end}/${size}`);
	headers.set("Content-Length", String(end - start + 1));
	return new Response(headOnly ? null : body.slice(start, end + 1), { status: 206, headers });
}
