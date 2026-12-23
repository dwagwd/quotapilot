// Footer language picker on the generated pages: every option carries the address of the same page in that language.
(function () {
  "use strict";
  var sel = document.querySelector("[data-lang-select]");
  if (!sel) return;
  sel.addEventListener("change", function () {
    var o = sel.options[sel.selectedIndex];
    try { localStorage.setItem("aqw-lang", o.value); } catch (e) { /* storage blocked: the address alone decides */ }
    if (o.dataset.href) location.assign(o.dataset.href);
  });
})();
