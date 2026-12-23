(() => {
  const root = document.documentElement;
  const stored = key => {
    try { return localStorage.getItem(key); } catch { return null; }
  };
  const store = (key, value) => {
    try { localStorage.setItem(key, value); } catch {}
  };
  let language = stored('peekat-language');
  if (!['en', 'zh'].includes(language)) language = /^zh/i.test(navigator.language) ? 'zh' : 'en';
  const localized = Array.from(document.querySelectorAll('[data-zh]'), node => [node, node.textContent]);
  const systemTheme = matchMedia('(prefers-color-scheme: dark)');
  const savedTheme = stored('peekat-theme');
  if (['light', 'dark'].includes(savedTheme)) root.dataset.theme = savedTheme;
  const languageButton = document.querySelector('#language');
  const themeButton = document.querySelector('#theme');
  const copyButtons = [...document.querySelectorAll('[data-copy]')];
  const time = document.querySelector('time');
  const dragStatus = document.querySelector('#drag-status');
  let demoComplete = false;
  let releaseDate;

  const say = (english, chinese) => language === 'zh' ? chinese : english;
  const dark = () => (root.dataset.theme ?? (systemTheme.matches ? 'dark' : 'light')) === 'dark';

  function renderTheme() {
    themeButton.textContent = dark() ? '☀' : '◐';
    const label = dark() ? say('Switch to light mode', '切换到浅色模式') : say('Switch to dark mode', '切换到深色模式');
    themeButton.setAttribute('aria-label', label);
    themeButton.title = label;
  }

  function renderReleaseDate() {
    if (!releaseDate) return;
    time.dateTime = releaseDate.toISOString();
    time.textContent = new Intl.DateTimeFormat(language === 'zh' ? 'zh-CN' : 'en', { dateStyle: 'medium' }).format(releaseDate);
    time.hidden = false;
  }

  function renderDemo() {
    dragStatus.textContent = demoComplete ? say('PeekatShot added in this demo. Grant the real permission in System Settings.', '演示中已添加 PeekatShot。实际权限请在「系统设置」中开启。') : '';
  }

  function renderLanguage() {
    root.lang = language;
    document.title = say('PeekatShot — Screen capture for macOS', 'PeekatShot — macOS 截屏工具');
    languageButton.setAttribute('aria-label', say('切换到中文', 'Switch to English'));
    for (const [node, english] of localized) node.textContent = say(english, node.dataset.zh);
    for (const button of copyButtons) renderCopy(button);
    renderTheme();
    renderReleaseDate();
    renderDemo();
  }

  function renderCopy(button) {
    const label = button.querySelector('[data-zh]');
    if (button.dataset.state === 'success') label.textContent = say('Copied ✓', '已复制 ✓');
    else if (button.dataset.state === 'error') label.textContent = say('Copy manually', '请手动复制');
    else label.textContent = say('Copy', '复制');
  }

  languageButton.addEventListener('click', () => {
    language = say('zh', 'en');
    store('peekat-language', language);
    renderLanguage();
  });
  themeButton.addEventListener('click', () => {
    root.dataset.theme = dark() ? 'light' : 'dark';
    store('peekat-theme', root.dataset.theme);
    renderTheme();
  });
  systemTheme.addEventListener('change', renderTheme);

  const tabs = [...document.querySelectorAll('[role="tab"]')];
  function selectTab(selected) {
    for (const tab of tabs) {
      const active = selected === tab;
      tab.setAttribute('aria-selected', String(active));
      tab.tabIndex = active ? 0 : -1;
      document.getElementById(tab.getAttribute('aria-controls')).hidden = !active;
    }
  }
  tabs.forEach((tab, index) => {
    tab.addEventListener('click', () => selectTab(tab));
    tab.addEventListener('keydown', event => {
      const next = { ArrowRight: (index + 1) % tabs.length, ArrowLeft: (index + tabs.length - 1) % tabs.length, Home: 0, End: tabs.length - 1 }[event.key];
      if (next === undefined) return;
      event.preventDefault();
      selectTab(tabs[next]);
      tabs[next].focus();
    });
  });

  const filters = [...document.querySelectorAll('[data-filter]')];
  const rows = [...document.querySelectorAll('[data-group]')];
  for (const filter of filters) filter.addEventListener('click', () => {
    for (const button of filters) button.setAttribute('aria-pressed', String(button === filter));
    for (const row of rows) row.hidden = filter.dataset.filter !== '0' && filter.dataset.filter !== row.dataset.group;
  });

  for (const button of copyButtons) {
    let reset;
    button.addEventListener('click', async () => {
      clearTimeout(reset);
      try {
        await navigator.clipboard.writeText(button.previousElementSibling.textContent);
        button.dataset.state = 'success';
      } catch {
        button.dataset.state = 'error';
      }
      renderCopy(button);
      reset = setTimeout(() => {
        delete button.dataset.state;
        renderCopy(button);
      }, 1700);
    });
  }

  const dragIcon = document.querySelector('#drag-icon');
  const dropZone = document.querySelector('#drop-zone');
  const dragType = 'application/x-peekat-permission-demo';
  function completeDemo() {
    demoComplete = true;
    dropZone.classList.remove('over');
    dropZone.classList.add('added');
    renderDemo();
  }
  dragIcon.addEventListener('click', completeDemo);
  dragIcon.addEventListener('dragstart', event => {
    event.dataTransfer.setData(dragType, 'PeekatShot');
    event.dataTransfer.effectAllowed = 'copy';
  });
  dropZone.addEventListener('dragover', event => {
    if (!event.dataTransfer.types.includes(dragType)) return;
    event.preventDefault();
    event.dataTransfer.dropEffect = 'copy';
    dropZone.classList.add('over');
  });
  dropZone.addEventListener('dragleave', () => dropZone.classList.remove('over'));
  dragIcon.addEventListener('dragend', () => dropZone.classList.remove('over'));
  dropZone.addEventListener('drop', event => {
    event.preventDefault();
    if (event.dataTransfer.getData(dragType) === 'PeekatShot') completeDemo();
  });

  renderLanguage();

  async function loadRelease() {
    try {
      const response = await fetch('https://api.github.com/repos/larryyssssssss/PeekatShot/releases/latest', {
        signal: AbortSignal.timeout(8000)
      });
      if (!response.ok) return;
      const release = await response.json();
      if (typeof release.tag_name === 'string' && release.tag_name.trim()) {
        for (const node of document.querySelectorAll('[data-version]')) node.textContent = release.tag_name;
        const name = `PeekatShot-${release.tag_name.replace(/^v/, '')}-macOS.dmg`;
        const asset = release.assets?.find(asset => asset.name === name);
        if (asset?.browser_download_url) {
          for (const link of document.querySelectorAll('[data-download]')) link.href = asset.browser_download_url;
        }
      }
      const published = new Date(release.published_at);
      if (release.published_at && Number.isFinite(published.getTime())) {
        releaseDate = published;
        renderReleaseDate();
      }
    } catch {
      // The latest release page remains available from every download button.
    }
  }
  loadRelease();
})();
