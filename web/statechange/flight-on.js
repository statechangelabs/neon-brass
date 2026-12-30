// Runs before the first paint, so the page is laid out for flying from the start and nothing jumps.
// Without it, or where it says no, the page keeps its still pictures.
try {
	if (!matchMedia("(prefers-reduced-motion: reduce)").matches && !(navigator.connection && navigator.connection.saveData) &&
		window.WebGL2RenderingContext && window.DecompressionStream && window.IntersectionObserver)
		document.documentElement.dataset.flight = "on";
} catch (e) { /* still pictures */ }
