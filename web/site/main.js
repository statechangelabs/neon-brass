// Neon Brass landing page (#66): the scroll-driven match, the HUD, the typed thinking text,
// the fight clip and the download buttons. The page reads fine without this script: the
// first scene stays up and the downloads are plain links.
(function () {
	"use strict";
	var doc = document.documentElement;
	var reduce = window.matchMedia("(prefers-reduced-motion: reduce)");
	var small = window.matchMedia("(max-width: 760px)");
	function calm() { return reduce.matches; }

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
	var video = shots.fight ? shots.fight.querySelector("video") : null;
	var playBtn = document.querySelector(".play-clip");
	var current = null;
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

	function loadVideo() {
		if (!video || video.dataset.loaded) return;
		var lite = small.matches || (navigator.connection && navigator.connection.saveData);
		video.src = lite ? video.dataset.srcSmall : video.dataset.srcLarge;
		if (lite) video.poster = video.dataset.posterSmall;
		video.dataset.loaded = "1";
	}
	function playVideo() {
		loadVideo();
		var p = video.play();
		// Only a blocked autoplay needs the button; a play() cut short by scrolling away does not.
		if (p && p.catch) p.catch(function (e) { if (playBtn && e && e.name === "NotAllowedError") playBtn.hidden = false; });
	}
	function syncVideo(on) {
		if (!video) return;
		if (!on) { if (!video.paused) video.pause(); return; }
		if (calm()) { if (playBtn) playBtn.hidden = false; return; }
		playVideo();
	}
	if (playBtn) playBtn.addEventListener("click", function () {
		loadVideo();
		if (video.paused) { playBtn.textContent = "Pause the clip"; video.play(); }
		else { playBtn.textContent = "Play the clip"; video.pause(); }
	});

	function activate(step) {
		var name = step.dataset.shot;
		if (name === current) return;
		current = name;
		Object.keys(shots).forEach(function (k) { shots[k].classList.toggle("is-on", k === name); });
		var idx = order.indexOf(name);
		rail.forEach(function (li, i) { li.classList.toggle("is-on", i === idx); li.classList.toggle("is-done", i < idx); });
		stage.dataset.hud = step.dataset.hudOff || "";
		if (step.dataset.clock) setHud(step);
		syncVideo(name === "fight");
		if (name === "think") typeAll(step);
	}

	// A step is current while it crosses the middle of the viewport.
	var io = new IntersectionObserver(function (entries) {
		entries.forEach(function (e) { if (e.isIntersecting) activate(e.target); });
	}, { rootMargin: "-50% 0px -50% 0px" });
	steps.forEach(function (s) { io.observe(s); });

	// Start fetching the clip a little before it is needed.
	var fightStep = steps.filter(function (s) { return s.dataset.shot === "fight"; })[0];
	if (fightStep && video && !calm()) {
		new IntersectionObserver(function (entries, obs) {
			if (entries[0].isIntersecting) { loadVideo(); video.preload = "auto"; obs.disconnect(); }
		}, { rootMargin: "100% 0px 100% 0px" }).observe(fightStep);
	}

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
