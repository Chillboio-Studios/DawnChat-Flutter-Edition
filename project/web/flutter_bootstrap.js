{{flutter_js}}
{{flutter_build_config}}

(function () {
  var statusEl = document.getElementById('dc-loader-status');
  function setStatus(text) {
    if (statusEl) statusEl.textContent = text;
  }

  _flutter.loader.load({
    onEntrypointLoaded: async function (engineInitializer) {
      setStatus('Starting DawnChat...');
      var appRunner = await engineInitializer.initializeEngine();
      await appRunner.runApp();
    },
  });
})();
