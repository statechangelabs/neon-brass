// Neon Brass landing page (#66, #82, #84): the in-engine clips behind the hero, each scene of the
// match and the online section, the scroll-driven match, the HUD, the typed thinking text and the
// download buttons. The page reads fine without this script: every scene keeps its poster and the
// downloads are plain links.
(function () {
	"use strict";
	var doc = document.documentElement;
	var reduce = window.matchMedia("(prefers-reduced-motion: reduce)");
	var lessData = window.matchMedia("(prefers-reduced-data: reduce)");
	var small = window.matchMedia("(max-width: 760px)");
	function calm() { return reduce.matches; }
	// Reduced motion or Save-Data: posters only. No clip loads or plays by itself.
	function still() {
		return reduce.matches || lessData.matches || !!(navigator.connection && navigator.connection.saveData);
	}

	// --- Clips ----------------------------------------------------------------------------------
	// A <video data-clip="x"> loads /video/x-1280x720.mp4, or on a phone the 720x720 square cut,
	// only when asked to. It turns visible (.is-live) once it really plays, so until then, or if
	// autoplay is refused, the poster picture under it shows. scripts/web_clips.sh makes them.
	function load(v) {
		if (v.dataset.loaded) return;
		v.dataset.loaded = "1";
		v.preload = "auto";
		v.src = "/video/" + v.dataset.clip + (small.matches ? "-720x720.mp4" : "-1280x720.mp4");
	}
	function play(v, onRefused) {
		load(v);
		var p = v.play();
		// Only a refused autoplay (Low Power Mode on an iPhone, a browser setting) matters here;
		// a play() cut short by a pause() from scrolling on does not.
		if (p && p.catch) p.catch(function (e) { if (onRefused && e && e.name === "NotAllowedError") onRefused(); });
	}
	function pause(v) { if (!v.paused) v.pause(); }
	Array.prototype.forEach.call(document.querySelectorAll("video[data-clip]"), function (v) {
		v.addEventListener("playing", function () { v.classList.add("is-live"); });
	});

	// The hero's fight plays from the first moment, and only while the hero is on screen.
	var hero = document.querySelector(".hero");
	var heroClip = hero && hero.querySelector("video[data-clip]");
	var heroSeen = true;
	function syncHero() {
		if (!heroClip) return;
		if (heroSeen && !still()) play(heroClip); else pause(heroClip);
	}
	syncHero();
	// "On screen" means at least 2% of it shows, so a hero scrolled to its last pixel stops.
	var SEEN = { threshold: [0, 0.02] };
	if (heroClip && "IntersectionObserver" in window) {
		new IntersectionObserver(function (entries) {
			heroSeen = entries[0].intersectionRatio >= 0.02;
			syncHero();
		}, SEEN).observe(hero);
	}
	// Scene clips start downloading only after the hero's has started (or 2.5 s at most), so
	// they do not compete with it for the first second.
	function afterHero(fn) {
		var done = false;
		function go() { if (!done) { done = true; fn(); } }
		if (!heroClip || still()) { go(); return; }
		heroClip.addEventListener("playing", go);
		setTimeout(go, 2500);
	}

	// --- Scenes outside the match (#84: playing online) ---------------------------------------
	// The rules of the match's scenes: the clip loads once its section is within three quarters of
	// a screen, and only after the hero's has started; it plays only while the section is on
	// screen; under reduced motion or Save-Data it never loads and the poster (a lazy image) stays.
	if ("IntersectionObserver" in window) {
		Array.prototype.forEach.call(document.querySelectorAll(".scene"), function (sc) {
			var vids = Array.prototype.slice.call(sc.querySelectorAll("video[data-clip]"));
			if (!vids.length) return;
			var seen = false;
			function sync() { vids.forEach(function (v) { if (seen && !still()) play(v); else pause(v); }); }
			new IntersectionObserver(function (entries) {
				seen = entries[0].intersectionRatio >= 0.02;
				sync();
			}, SEEN).observe(sc);
			afterHero(function () {
				var near = new IntersectionObserver(function (entries) {
					if (!entries[0].isIntersecting) return;
					if (!still()) vids.forEach(load);
					near.disconnect();
				}, { rootMargin: "75% 0px 75% 0px" });
				near.observe(sc);
			});
			if (reduce.addEventListener) reduce.addEventListener("change", sync);
			else if (reduce.addListener) reduce.addListener(sync);
		});
	}

	// --- Downloads: highlight the visitor's platform ------------------------------------------
	function detectOS() {
		var ua = navigator.userAgent || "";
		var p = (navigator.userAgentData && navigator.userAgentData.platform) || navigator.platform || "";
		// iPadOS reports a Mac platform; touch points give it away.
		if (/iPhone|iPad|iPod|Android/i.test(ua) || (/Mac/i.test(p) && navigator.maxTouchPoints > 1)) return "mobile";
		if (/Mac/i.test(p) || /Mac OS X/i.test(ua)) return "mac";
		if (/Win/i.test(p) || /Windows/i.test(ua)) return "windows";
		if (/CrOS/i.test(ua)) return null;
		if (/Linux|X11/i.test(p) || /Linux|X11/i.test(ua)) return "linux";
		return null;
	}
	var NAMES = { mac: "Mac", windows: "Windows", linux: "Linux" };
	var os = detectOS();
	var heroDl = document.getElementById("hero-dl");
	if (os && NAMES[os]) {
		var btn = document.querySelector('.dl[data-os="' + os + '"]');
		if (btn) btn.classList.add("is-you");
		if (heroDl) {
			heroDl.textContent = "Download for " + NAMES[os];
			heroDl.href = "/download/" + os;
		}
	} else if (os === "mobile") {
		var note = document.querySelector(".mobile-note");
		if (note) note.hidden = false;
	}

	// Version and size under each button, from the release the buttons point at (#67,
	// docs/downloads.md). Until one is published the buttons lead to a "not published yet" page,
	// so say that here too.
	if (window.fetch && document.querySelector(".dl-meta")) {
		fetch("/download/latest.json", { cache: "no-cache" }).then(function (r) {
			if (r.status === 404) {
				var status = document.querySelector(".dl-status");
				if (status) {
					status.textContent = "The first release is not out yet. These buttons work as soon as it is.";
					status.hidden = false;
				}
				return null;
			}
			return r.ok ? r.json() : null;
		}).then(function (m) {
			if (!m || !m.files) return;
			Object.keys(NAMES).forEach(function (p) {
				var meta = document.querySelector('.dl[data-os="' + p + '"] .dl-meta');
				var f = m.files[p];
				if (!meta) return;
				meta.textContent = f && f.size ? m.version + " · " + Math.max(1, Math.round(f.size / 1e6)) + " MB" : "Not published yet";
			});
		}).catch(function () {});
	}

	// --- The match: which scene is on screen --------------------------------------------------
	var stage = document.querySelector(".stage");
	var steps = Array.prototype.slice.call(document.querySelectorAll(".step"));
	if (!stage || !steps.length || !("IntersectionObserver" in window)) return;
	var shots = {};
	Array.prototype.forEach.call(stage.querySelectorAll(".shot"), function (s) { shots[s.dataset.shot] = s; });
	var rail = Array.prototype.slice.call(stage.querySelectorAll(".rail li"));
	var order = steps.map(function (s) { return s.dataset.shot; });
	var hud = {};
	Array.prototype.forEach.call(stage.querySelectorAll("[data-hud]"), function (el) { hud[el.dataset.hud] = el; });
	var clips = {};
	Object.keys(shots).forEach(function (k) {
		clips[k] = Array.prototype.slice.call(shots[k].querySelectorAll("video[data-clip]"));
	});
	var fightClip = clips.fight && clips.fight[0];
	var playBtn = document.querySelector(".play-clip");
	var refused = false;   // the browser refused to autoplay the fight clip
	var chosen = false;    // the visitor pressed Play on it
	var current = null;
	var stageSeen = false;
	var shown = { b0: 442, p0: 6, b1: 430, p1: 6, clock: 11 };

	function secs(clock) { var m = /^(\d+):(\d+)$/.exec(clock || ""); return m ? (+m[1]) * 60 + (+m[2]) : null; }
	function fmt(s) { s = Math.max(0, Math.round(s)); var m = Math.floor(s / 60), r = s % 60; return (m < 10 ? "0" : "") + m + ":" + (r < 10 ? "0" : "") + r; }

	// Count the HUD numbers from the last scene's values to this one's, like a fast-forward.
	var anim = 0;
	function setHud(step) {
		var target = {
			b0: +step.dataset.b0, p0: +step.dataset.p0, b1: +step.dataset.b1, p1: +step.dataset.p1,
			clock: secs(step.dataset.clock)
		};
		var from = {};
		Object.keys(shown).forEach(function (k) { from[k] = shown[k]; });
		cancelAnimationFrame(anim);
		function paint(t) {
			Object.keys(target).forEach(function (k) {
				if (target[k] === null || isNaN(target[k])) return;
				var v = from[k] + (target[k] - from[k]) * t;
				shown[k] = v;
				if (!hud[k]) return;
				hud[k].textContent = k === "clock" ? fmt(v) : String(Math.round(v));
			});
		}
		if (calm()) { paint(1); return; }
		var t0 = performance.now(), dur = 650;
		(function frame(now) {
			var t = Math.min(1, (now - t0) / dur);
			paint(1 - Math.pow(1 - t, 3));
			if (t < 1) anim = requestAnimationFrame(frame);
		})(t0);
	}

	// Only the scene on screen plays; every other clip waits, paused where it was.
	function syncClips() {
		var on = current || order[0];
		Object.keys(clips).forEach(function (k) {
			clips[k].forEach(function (v) {
				if (k !== on || !stageSeen) { pause(v); return; }
				if (!still()) play(v, v === fightClip ? function () { refused = true; syncButton(); } : null);
				else if (v === fightClip && chosen) play(v);
			});
		});
		if (on !== "fight" && chosen) { chosen = false; syncButton(); }
	}
	// The fight's Play button: under reduced motion or Save-Data, or when autoplay was refused.
	function syncButton() {
		if (!playBtn) return;
		playBtn.hidden = !(still() || refused);
		playBtn.textContent = chosen ? "Pause the clip" : "Play the clip";
	}
	if (playBtn && fightClip) playBtn.addEventListener("click", function () {
		chosen = fightClip.paused;
		if (chosen) { refused = false; play(fightClip); } else pause(fightClip);
		syncButton();
	});
	syncButton();

	function activate(step) {
		var name = step.dataset.shot;
		if (name === current) return;
		current = name;
		if (shots[name]) showPoster(shots[name]);
		Object.keys(shots).forEach(function (k) { shots[k].classList.toggle("is-on", k === name); });
		var idx = order.indexOf(name);
		rail.forEach(function (li, i) { li.classList.toggle("is-on", i === idx); li.classList.toggle("is-done", i < idx); });
		stage.dataset.hud = step.dataset.hudOff || "";
		if (step.dataset.clock) setHud(step);
		syncClips();
		if (name === "think") typeAll(step);
	}

	// A step is current while it crosses the middle of the viewport.
	var io = new IntersectionObserver(function (entries) {
		entries.forEach(function (e) { if (e.isIntersecting) activate(e.target); });
	}, { rootMargin: "-50% 0px -50% 0px" });
	steps.forEach(function (s) { io.observe(s); });

	// Clips play only while the stage is on screen at all.
	new IntersectionObserver(function (entries) {
		stageSeen = entries[0].intersectionRatio >= 0.02;
		syncClips();
	}, SEEN).observe(stage);

	// A scene's poster, and its clip unless the visitor asked for stills, load once its step is
	// within three quarters of a screen of the viewport.
	function showPoster(fig) {
		Array.prototype.forEach.call(fig.querySelectorAll("source[data-srcset], img[data-srcset]"), function (el) {
			el.srcset = el.dataset.srcset;
			el.removeAttribute("data-srcset");
		});
		Array.prototype.forEach.call(fig.querySelectorAll("img[data-src]"), function (el) {
			el.src = el.dataset.src;
			el.removeAttribute("data-src");
		});
	}
	afterHero(function () {
		var near = new IntersectionObserver(function (entries) {
			entries.forEach(function (e) {
				if (!e.isIntersecting) return;
				var name = e.target.dataset.shot;
				if (shots[name]) showPoster(shots[name]);
				if (!still()) (clips[name] || []).forEach(load);
				near.unobserve(e.target);
			});
		}, { rootMargin: "75% 0px 75% 0px" });
		steps.forEach(function (s) { near.observe(s); });
	});

	// Turning reduced motion on stops every clip; turning it off starts the one on screen.
	function onPrefs() { syncHero(); syncClips(); syncButton(); }
	if (reduce.addEventListener) reduce.addEventListener("change", onPrefs);
	else if (reduce.addListener) reduce.addListener(onPrefs);

	// --- Thinking text: typed out once, like the in-game panel streaming a reply -------------
	var typedOnce = false;
	function typeAll(step) {
		if (typedOnce) return;
		typedOnce = true;
		var els = Array.prototype.slice.call(step.querySelectorAll("[data-type]"));
		if (calm()) return;
		var delay = 0;
		els.forEach(function (el) {
			var text = el.textContent;
			el.textContent = "";
			var sr = document.createElement("span");
			sr.className = "sr-only";
			sr.textContent = text;
			var vis = document.createElement("span");
			vis.className = "typed";
			vis.setAttribute("aria-hidden", "true");
			el.appendChild(sr);
			el.appendChild(vis);
			var i = 0, start = delay;
			setTimeout(function tick() {
				i = Math.min(text.length, i + 3);
				vis.textContent = text.slice(0, i);
				if (i < text.length) setTimeout(tick, 16);
				else vis.classList.add("done");
			}, start);
			delay += Math.ceil(text.length / 3) * 16 + 250;
		});
	}

	doc.classList.add("js");
})();
