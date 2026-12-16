(() => {
  const byId = id => document.getElementById(id);
  const ru = document.documentElement.lang.startsWith('ru');
  const fields = ['source', 'music', 'video'].map(key => byId('pick-' + key));
  const saved = new URLSearchParams(location.search).get('route');
  if (/^[01]{3}$/.test(saved)) fields.forEach((field,i) => field.selectedIndex = Number(saved[i]));
  function show() {
    const choices = fields.map(field => field.selectedIndex);
    const [tabs, music, video] = choices;
    const same = music === video;
    const output = fields[1].options[music].text;
    const labels = fields.slice(1).map(field => field.options[field.selectedIndex].text.toLowerCase());
    const summary = ru ? 'Музыка → ' + labels[0] + '. Видео → ' + labels[1] + '. ' :
      'Music → ' + labels[0] + '. Video → ' + labels[1] + '. ';
    const message = same ?
      (ru ? 'Один выход. Если оба источника используют системный звук, выберите «' + output + '» в настройках звука macOS.' :
        'One output. If both sources follow the system sound setting, select ' + output + ' in macOS Sound settings.') :
      tabs ? (ru ? 'Pro и расширение для Chrome или Brave. Бесплатный вариант — откройте музыку и видео в разных приложениях.' :
        'Use Pro with the Chrome or Brave extension. For a free setup, open music and video in separate apps.') :
      (ru ? 'Подойдёт Free. Запустите воспроизведение в обоих приложениях и выберите выход в каждой строке SpotRoute. Бесплатно до трёх приложений.' :
        'Free covers this setup. Play both apps and pick an output in each SpotRoute row. Up to three apps are free.');
    byId('plan-result').textContent = summary + message;
    const guide = byId('plan-guide');
    guide.href = (tabs && !same ? 'chrome-tab-audio' : 'mac-audio-outputs') + (ru ? '-ru' : '') + '.html';
    guide.dataset.goatcounterClick = 'guide-' + (same ? 'single' : tabs ? 'tabs' : 'apps') + (ru ? '-ru' : '-en');
    byId('plan-share').href = '?route=' + choices.join('') + '#try-route';
  }
  fields.forEach(field => field.addEventListener('change',show));
  show();
})();
