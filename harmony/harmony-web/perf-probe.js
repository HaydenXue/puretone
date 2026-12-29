/* 弥音 · MELUNE — 转场帧率探针（诊断用，成本可忽略：只在播放页转场期间采样 1.8s）
 * 触发：.np-overlay 的 transform 过渡开始（transitionrun/transitionstart）
 * 输出：console.log('[perf] ...') → ArkTS onConsole → hilog
 */
(function () {
  var sampling = false;
  function log() {
    try {
      console.log.apply(console, ['[perf]'].concat([].slice.call(arguments)));
    } catch (e) {}
  }
  function startSampling(tag) {
    if (sampling || typeof requestAnimationFrame !== 'function') return;
    sampling = true;
    var frames = [];
    var t0 = performance.now();
    var last = t0;
    function tick(now) {
      frames.push(now - last);
      last = now;
      if (now - t0 < 1800) {
        requestAnimationFrame(tick);
        return;
      }
      sampling = false;
      var f = frames.slice(1).sort(function (a, b) { return a - b; });
      if (!f.length) return;
      var sum = 0;
      for (var i = 0; i < f.length; i++) sum += f[i];
      var slow = 0;
      for (var j = 0; j < f.length; j++) if (f[j] > 34) slow++;
      log(
        tag,
        'n=' + f.length,
        'avg=' + (sum / f.length).toFixed(1) + 'ms',
        'p50=' + f[Math.floor(f.length * 0.5)].toFixed(1),
        'p90=' + f[Math.floor(f.length * 0.9)].toFixed(1),
        'max=' + f[f.length - 1].toFixed(1),
        'slow=' + slow + '/' + f.length,
      );
      var head = [];
      for (var k = 0; k < Math.min(12, frames.length); k++) head.push(Math.round(frames[k]));
      log(tag, 'head=' + head.join(','));
      var spikes = [];
      for (var m = 1; m < frames.length; m++) {
        if (frames[m] > 25) spikes.push(m + ':' + Math.round(frames[m]));
      }
      log(tag, 'spikes=' + (spikes.join(' ') || 'none'));
    }
    requestAnimationFrame(tick);
  }
  function isSheet(el) {
    return !!(el && el.classList && el.classList.contains('np-overlay'));
  }
  ['transitionrun', 'transitionstart'].forEach(function (name) {
    document.addEventListener(
      name,
      function (e) {
        if (isSheet(e.target) && e.propertyName === 'transform') startSampling('sheet-enter');
      },
      true,
    );
  });
  if (window.PerformanceObserver) {
    try {
      new PerformanceObserver(function (list) {
        list.getEntries().forEach(function (e) {
          if (e.duration > 50) log('longtask', Math.round(e.duration) + 'ms');
        });
      }).observe({ entryTypes: ['longtask'] });
    } catch (e) {}
  }
})();
