// The landing page: the download buttons (whose computer this is, which version is out and since when)
// and the flight over the city (flight.js), which starts only when the page is laid out for it
// (flight-on.js). The page reads and downloads without this script.
const NAMES = { mac: "Mac", windows: "Windows", linux: "Linux" };

function system() {
	const ua = navigator.userAgent || "", p = (navigator.userAgentData && navigator.userAgentData.platform) || navigator.platform || "";
	// iPadOS calls itself a Mac; touch points give it away.
	if (/iPhone|iPad|iPod|Android/i.test(ua) || (/Mac/i.test(p) && navigator.maxTouchPoints > 1)) return "phone";
	if (/Mac/i.test(p) || /Mac OS X/i.test(ua)) return "mac";
	if (/Win/i.test(p) || /Windows/i.test(ua)) return "windows";
	return !/CrOS/i.test(ua) && /Linux|X11/i.test(p + ua) ? "linux" : "";
}
const os = system(), hero = document.getElementById("hero-dl");
if (NAMES[os]) {
	const mine = document.querySelector(`.dl[data-os="${os}"]`);
	mine.classList.add("is-you");
	hero.textContent = "Download for " + NAMES[os];
	hero.href = mine.href;
} else if (os === "phone") {
	document.querySelector(".mobile-note").hidden = false;
	if (navigator.share) { // the phone cannot run the game: its button hands the link on to a computer
		hero.textContent = "Send link to your computer";
		hero.addEventListener("click", (e) => { e.preventDefault(); navigator.share({ title: "Neon Brass", url: location.origin + "/" }).catch(() => { /* closed again */ }); });
		document.querySelector(".phone-note").hidden = false;
	}
}

// The buttons always lead to the newest release; this says which one that is and when it came out.
fetch("/download/latest.json", { cache: "no-cache" }).then((r) => (r.ok ? r.json() : null)).then((m) => {
	if (!m || !m.files) return;
	const line = document.querySelector(".release"), day = new Date(m.published_at || m.built_at);
	line.textContent = `Version ${m.version}` + (isNaN(day) ? "" : `, released ${day.toLocaleDateString("en", { year: "numeric", month: "long", day: "numeric" })}`);
	line.hidden = false;
	for (const p of Object.keys(NAMES)) {
		const f = m.files[p];
		if (f && f.size) document.querySelector(`.dl[data-os="${p}"] .dl-meta`).textContent = Math.round(f.size / 1e6) + " MB";
	}
	// The Mac and Windows packages can be signed independently.
	for (const note of document.querySelectorAll("[data-unsigned]"))
		note.hidden = m.signed?.[note.dataset.unsigned] !== false;
}).catch(() => { /* the buttons work all the same */ });

// --- The trailer ----------------------------------------------------------------------------------
// Its links lead to YouTube. Where the browser has <dialog>, it plays over the page instead, and only then is YouTube asked.
let flight = null; // the flight, once it runs (below)
const film = document.querySelector(".film");
if (film.showModal) {
	const frame = film.querySelector(".film-frame");
	for (const a of document.querySelectorAll("[data-trailer]")) a.addEventListener("click", (e) => {
		if (e.metaKey || e.ctrlKey || e.shiftKey || e.button) return; // a tab of its own, as asked
		e.preventDefault();
		const v = document.createElement("iframe");
		v.title = "The trailer of Neon Brass"; v.allow = "autoplay; encrypted-media; picture-in-picture; fullscreen"; v.allowFullscreen = true;
		v.src = "https://www.youtube-nocookie.com/embed/" + new URL(a.href).pathname.slice(1) + "?autoplay=1&rel=0&playsinline=1";
		frame.replaceChildren(v);
		film.showModal();
		if (flight) flight.hold(true); // one film at a time
	});
	film.querySelector("button").addEventListener("click", () => film.close());
	film.addEventListener("click", (e) => { if (e.target === film) film.close(); }); // beside the picture
	film.addEventListener("close", () => { frame.replaceChildren(); if (flight) flight.hold(false); });
}

// --- The flight -----------------------------------------------------------------------------------
const root = document.documentElement, canvas = document.getElementById("flight");
const calm = matchMedia("(prefers-reduced-motion: reduce)");
function still() { // back to the calm page, wherever the visitor is on it
	if (!root.dataset.flight) return;
	const here = [...document.querySelectorAll(".hero, .stop, .landed")].reduce((a, el) => (el.getBoundingClientRect().top < innerHeight / 2 ? el : a), null);
	const deep = here && here.matches(".landed") ? here.getBoundingClientRect().top : 0;
	delete root.dataset.flight;
	delete canvas.dataset.ready;
	if (flight) flight.end();
	flight = null;
	if (here && !here.matches(".hero")) scrollTo({ top: here.getBoundingClientRect().top + scrollY - deep, behavior: "instant" });
}
if (root.dataset.flight) {
	calm.addEventListener("change", () => calm.matches && still());
	const { STOPS } = await import("/flight/stops.js");
	const stops = STOPS.map((s) => {
		const el = document.querySelector(s.free ? s.el : `[data-stop="${s.name}"]`);
		const screen = el.querySelector(".screen picture");
		if (s.cut) screen.style.setProperty("--cut", `${s.cut[2]} / ${s.cut[3]}`); // the frame has its shape before its picture is there
		return { ...s, el, pane: s.free ? el : el.querySelector(".pane"), screen };
	});
	import("/flight.js").then(({ startFlight }) => startFlight(canvas, stops, () => { canvas.dataset.ready = ""; }, still))
		.then((f) => { flight = f; if (!root.dataset.flight) f.end(); else window.flight = f; })
		.catch((e) => { console.warn("The flight is off:", e.message); still(); });

	const rail = document.querySelector(".rail"), links = [...rail.querySelectorAll("a")], sections = links.map((a) => document.getElementById(a.dataset.rail));
	const landed = document.querySelector(".landed");
	// A link to a part below the flight goes there at once, not through six battles that nobody then looks at.
	for (const a of document.querySelectorAll('a[href^="#"]')) if (landed.querySelector(a.hash)) a.addEventListener("click", () => {
		root.style.scrollBehavior = "auto";
		setTimeout(() => { root.style.scrollBehavior = ""; }, 200);
	});
	const mark = () => {
		const y = innerHeight * 1.5, now = sections.reduce((a, el, i) => (el.getBoundingClientRect().top < y ? i : a), -1);
		links.forEach((a, i) => (i === now ? a.setAttribute("aria-current", "true") : a.removeAttribute("aria-current")));
		const on = scrollY > innerHeight * 0.5 && landed.getBoundingClientRect().top > innerHeight * 1.7; // gone before the closing picture
		rail.style.setProperty("--rail", on ? 1 : 0); rail.toggleAttribute("data-off", !on);
	};
	addEventListener("scroll", mark, { passive: true });
	mark();
}
