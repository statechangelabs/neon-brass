// Desktop downloads (#67). The packages live in the R2 bucket (binding BUILDS), written by
// scripts/desktop_deploy.sh; docs/downloads.md explains the layout.
//
//   /download/mac, /download/windows, /download/linux   302 to the latest release's file
//   /download/latest.json                                that release: version, commit, and each
//                                                        file's name, size, SHA-256 and URL
//   /download/preview/<platform>, /download/preview.json  the same for the preview channel, where a
//                                                        build is checked before it is released
//   /download/files/<version>/<file>                     the file itself, streamed from R2, with
//                                                        byte ranges so a broken download resumes
//
// With DOWNLOADS_FROM (web/wrangler.toml) new releases lie in storage of our own, under the same keys, and are passed on
// from there; the bucket then only holds the releases made before. A game takes an update only from this very address
// and follows no redirect (game/runner/updater.gd), so the bytes are streamed through and not redirected to.
//
// The platform URLs redirect rather than stream so that a resumed download keeps reading the
// version it started with, even if a new release goes out in between.
// web/site/_routes.json (and web/game/_routes.json for the browser build) sends /download/* here.

const CHANNELS = ["latest", "preview"];
const PLATFORMS = ["mac", "windows", "linux"];
const VERSION_RE = /^[0-9A-Za-z][0-9A-Za-z._-]{0,63}$/;
const FILE_RE = /^neon-brass-[0-9A-Za-z._-]+\.(zip|tar\.gz)$/;

export const onRequestGet = (context) => route(context, false);
export const onRequestHead = (context) => route(context, true);

async function route({ request, env, params }, headOnly) {
	const parts = Array.isArray(params.path) ? params.path : [params.path].filter(Boolean);
	const [a, b, c] = parts;
	if (parts.length === 1 && a.endsWith(".json") && CHANNELS.includes(a.slice(0, -5))) {
		return manifestResponse(env, a.slice(0, -5), headOnly);
	}
	if (parts.length === 1 && PLATFORMS.includes(a)) {
		return platformRedirect(env, request, "latest", a);
	}
	if (parts.length === 2 && CHANNELS.includes(a) && a !== "latest" && PLATFORMS.includes(b)) {
		return platformRedirect(env, request, a, b);
	}
	if (parts.length === 3 && a === "files" && VERSION_RE.test(b) && FILE_RE.test(c)) {
		return serveFile(env, request, `desktop/${b}/${c}`, c, headOnly);
	}
	return notFound("There is no download at this address. The downloads are /download/mac, /download/windows and /download/linux.");
}

// An object of our own storage as it answers, or null when it has none (the storage says 403 for that, since nobody may
// list it). Any other answer is an error and is never taken for "not there".
async function fromOurs(env, key, headOnly = false, asked = null) {
	if (!env.DOWNLOADS_FROM) return null;
	const headers = new Headers();
	for (const name of ["Range", "If-Range"]) {
		if (asked && asked.has(name)) headers.set(name, asked.get(name));
	}
	const r = await fetch(env.DOWNLOADS_FROM + key, { method: headOnly ? "HEAD" : "GET", headers, redirect: "manual" });
	if (r.status === 403 || r.status === 404) return null;
	if (![200, 206, 416].includes(r.status)) throw new Error(`storage answered ${r.status} for ${key}`);
	return r;
}

async function readManifest(env, channel) {
	const ours = await fromOurs(env, `desktop/${channel}.json`);
	if (ours) return ours.json();
	const obj = await env.BUILDS.get(`desktop/${channel}.json`);
	return obj === null ? null : obj.json();
}

async function manifestResponse(env, channel, headOnly) {
	const headers = new Headers({
		"Content-Type": "application/json; charset=utf-8",
		"Cache-Control": "no-cache",
		"Access-Control-Allow-Origin": "*",
	});
	const ours = await fromOurs(env, `desktop/${channel}.json`, headOnly);
	if (ours) {
		if (ours.headers.has("ETag")) headers.set("ETag", ours.headers.get("ETag"));
		return new Response(headOnly ? null : ours.body, { headers });
	}
	const obj = await env.BUILDS.get(`desktop/${channel}.json`);
	if (obj === null) {
		const body = JSON.stringify({ error: `No ${channel} desktop build has been published yet.` });
		return new Response(headOnly ? null : body, { status: 404, headers });
	}
	headers.set("ETag", obj.httpEtag);
	return new Response(headOnly ? null : obj.body, { headers });
}

async function platformRedirect(env, request, channel, platform) {
	const manifest = await readManifest(env, channel);
	const file = manifest && manifest.files && manifest.files[platform];
	if (!file) {
		return notFound(`The ${platform} download is not published yet. Check back soon.`);
	}
	const target = new URL(`/download/files/${manifest.version}/${file.name}`, request.url);
	return new Response(null, {
		status: 302,
		headers: { "Location": target.toString(), "Cache-Control": "no-store" },
	});
}

async function serveFile(env, request, key, name, headOnly) {
	const ours = await fromOurs(env, key, headOnly, request.headers);
	if (ours) {
		const headers = new Headers();
		for (const h of ["Content-Type", "Content-Length", "Content-Range", "ETag", "Last-Modified"]) {
			if (ours.headers.has(h)) headers.set(h, ours.headers.get(h));
		}
		asFile(headers, name);
		return new Response(headOnly ? null : ours.body, { status: ours.status, headers });
	}
	// Honour Range only when If-Range (sent by a resuming browser) still names this object.
	let range = request.headers;
	const ifRange = request.headers.get("If-Range");
	if (ifRange && request.headers.has("Range")) {
		const head = await env.BUILDS.head(key);
		if (head === null) {
			return notFound("This build is no longer available. Download the current one from /download/mac, /download/windows or /download/linux.");
		}
		if (ifRange !== head.httpEtag && ifRange !== head.uploaded.toUTCString()) {
			range = undefined;
		}
	}
	let obj;
	try {
		obj = headOnly ? await env.BUILDS.head(key) : await env.BUILDS.get(key, { range });
	} catch (err) {
		if (err instanceof Error && err.message.endsWith("(10039)")) {
			const head = await env.BUILDS.head(key);
			return new Response("Range Not Satisfiable", {
				status: 416,
				headers: { "Content-Range": `bytes */${head ? head.size : 0}` },
			});
		}
		throw err;
	}
	if (obj === null) {
		return notFound("This build is no longer available. Download the current one from /download/mac, /download/windows or /download/linux.");
	}
	const headers = new Headers();
	obj.writeHttpMetadata(headers);
	if (!headers.has("Content-Type")) {
		headers.set("Content-Type", name.endsWith(".tar.gz") ? "application/gzip" : "application/zip");
	}
	headers.set("ETag", obj.httpEtag);
	headers.set("Last-Modified", obj.uploaded.toUTCString());
	asFile(headers, name);
	const r = obj.range;
	if (!headOnly && r && typeof r.offset === "number" && typeof r.length === "number"
		&& r.length > 0 && r.length < obj.size) {
		headers.set("Content-Range", `bytes ${r.offset}-${r.offset + r.length - 1}/${obj.size}`);
		headers.set("Content-Length", String(r.length));
		return new Response(obj.body, { status: 206, headers });
	}
	headers.set("Content-Length", String(obj.size));
	return new Response(headOnly ? null : obj.body, { headers });
}

function asFile(headers, name) {
	headers.set("Content-Disposition", `attachment; filename="${name}"`);
	headers.set("Accept-Ranges", "bytes");
	headers.set("Cache-Control", "public, max-age=0, must-revalidate");
	headers.set("X-Content-Type-Options", "nosniff");
}

function notFound(message) {
	const body = `<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1"><title>Neon Brass download</title>
<style>body{margin:0;min-height:100vh;display:grid;place-items:center;background:#0b0b14;color:#e8e4d8;
font:16px/1.5 system-ui,sans-serif;padding:16px;box-sizing:border-box}main{max-width:32rem}
a{color:#4de1ff}</style></head><body><main><h1>Neon Brass</h1><p>${message}</p>
<p><a href="/">Back to the site</a></p></main></body></html>`;
	return new Response(body, {
		status: 404,
		headers: { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" },
	});
}
