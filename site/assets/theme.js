// Runs in <head> before first paint: apply a saved light/dark choice. No attribute = follow the system.
// The js class shows the parts that only work with scripts (see .js in home.css).
// The wait class keeps room on the home page for the reset data, so nothing jumps when it arrives.
document.documentElement.classList.add("js", "wait");
(function () { try { var t = localStorage.getItem("aqw-theme"); if (t === "light" || t === "dark") document.documentElement.setAttribute("data-theme", t); } catch (e) {} })();
