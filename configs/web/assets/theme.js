/* ServicePi shared theme. Load the early snippet in <head> before CSS
   rendering to avoid a flash of the wrong theme; call
   ServicePiTheme.init() (or use [data-theme-toggle]) in the body script. */
(function () {
  'use strict';
  var KEY = 'servicepi-theme';
  function preferred() {
    try { return window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light'; }
    catch (e) { return 'light'; }
  }
  function current() { return document.documentElement.dataset.theme || 'light'; }
  function apply(theme) { document.documentElement.dataset.theme = theme; }
  function init() {
    var saved = null;
    try { saved = localStorage.getItem(KEY); } catch (e) { /* private mode */ }
    apply(saved === 'dark' || saved === 'light' ? saved : preferred());
    document.querySelectorAll('[data-theme-toggle]').forEach(function (btn) {
      btn.addEventListener('click', function () { toggle(); });
    });
  }
  function toggle() {
    var next = current() === 'dark' ? 'light' : 'dark';
    apply(next);
    try { localStorage.setItem(KEY, next); } catch (e) { /* private mode */ }
    return next;
  }
  window.ServicePiTheme = { init: init, toggle: toggle, current: current, preferred: preferred };
})();
