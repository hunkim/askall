// ai.daum.net을 앱의 다른 칸과 같은 모양으로 보이게 한다. 글꼴, 크기, 색, 간격만 바꾸고 기능은 건드리지 않는다.
// 색은 Sources/Theme.swift, 크기와 간격은 Sources/Markdown.swift와 Sources/Views.swift에 맞춘다. blank는 Sources/Daum.swift가 넣어 준다.
(() => {
  // Daum의 글자 크기와 색은 --dds-로 시작하는 공통 값에서 나온다
  const all = (value, ...names) => names.map(n => `--dds-${n}: ${value} !important;`).join('');
  const size = (px, line, ...names) => names.map(n => all(px + 'px', `typography-${n}-size`) + all(line, `lineHeight-typography-${n}`)).join('');
  const kinds = (...names) => names.flatMap(n => [n + '-normal', n + '-emphasis', n + '-strong']);

  const page = `
    :root { --ink: #1D2848; --soft: #5A6684; --on-ink: #FFFFFF; --card: #FFFFFF; --inset: #F2F5FB; --line: #D6DEED; --tint: #2A62F5 }
    @media (prefers-color-scheme: dark) {
      :root { --ink: #EEF2FC; --soft: #9CA8C8; --on-ink: #131B31; --card: #172038; --inset: #202B49; --line: #2D3959; --tint: #7DB1FF }
    }
    :root, .aio-chat {
      ${size(13.5, 1.44, ...kinds('body-lg', 'body-md', 'body-sm'), 'body-lg-reading-normal', 'body-lg-reading-strong')}
      ${size(12.5, 1.4, ...kinds('caption'))} ${size(11.5, 1.3, ...kinds('label'))}
      ${size(18, 1.3, 'display-lg', 'display-md', 'title-xl', 'title-lg')} ${size(14.5, 1.3, 'title-md', 'title-sm')}
      ${all('var(--ink)', 'text-primary', 'text-secondary', 'icon-primary')}
      ${all('var(--soft)', 'text-tertiary', 'text-quaternary', 'text-subtle', 'icon-secondary', 'icon-tertiary', 'icon-quaternary', 'icon-subtle')}
      ${all('color-mix(in srgb, var(--soft) 55%, transparent)', 'text-disabled', 'icon-subtlest')}
      ${all('var(--tint)', 'text-link', 'text-state-info', 'icon-state-info', 'background-interaction-primary', 'border-focus')}
      ${all('var(--card)', 'background-surface-base', 'background-layer-popup', 'background-surface-widget', 'background-surface-onlayer', 'background-interaction-inverse')}
      ${all('var(--inset)', 'background-base', 'background-surface-on', 'background-layer-on', 'background-surface-subtle', 'background-surface-subtlest')}
      ${all('color-mix(in srgb, var(--ink) 5%, transparent)', 'background-state-hover')}
      ${all('var(--line)', 'border-divider-section', 'border-divider-item', 'border-divider-inline', 'border-card', 'border-input-default', 'border-button-outline', 'border-highlight', 'border-thumbnail-default')}
    }
    html, body, .aio-chat { background: var(--card) !important; color: var(--ink) }

    /* 입력창은 앱 아래쪽 하나만 쓴다. 로그인하라는 카드가 붙거나 보내지 못했을 때만 Daum의 입력창을 보인다 */
    html:not(.askall-manual) form.aio-chat-composer:not(:has(.aio-chat-login-card)) { display: none !important }
    html:not(.askall-manual) .aio-chat:not(:has(.aio-chat-login-card)) { --aio-chat-composer-top: 0px !important; --aio-chat-composer-reserve: 0px !important }
    /* 메뉴는 앱의 이름표 옆 단추로 연다 (Daum.menu) */
    .aio-chat-topbar { display: none !important }

    /* 질문과 답. 이어서 물으면 새 질문이 칸 맨 위로 올라온다 */
    .aio-chat { --aio-chat-query-top: 0px !important; --aio-chat-compact-max: none !important; --aio-chat-answer-reserve: calc(100dvh - var(--aio-chat-composer-top) - 84px) !important }
    .aio-chat .aio-chat-msg { max-width: none !important; padding-left: 18px !important; padding-right: 18px !important }
    .aio-chat .aio-chat-msg--user { padding-bottom: 14px }
    .aio-chat .aio-chat-msg--ai { padding-bottom: 26px }
    .aio-chat .aio-chat-msg--user dds-chat-bubble.aio-chat-msg__bubble {
      max-width: calc(100% - 30px);
      ${all('8px', 'spacing-12')} ${all('13px', 'spacing-16')} ${all('15px', 'radius-24', 'radius-4')}
      ${all('var(--ink)', 'background-surface-highlight-subtle')} ${all('var(--on-ink)', 'text-primary', 'text-secondary', 'icon-secondary')}
      ${all(500, 'typography-body-lg-normal-weight')} ${all(1.2, 'lineHeight-typography-body-lg-normal')} }

    /* 답을 기다리는 동안의 안내, 출처 */
    .moai-stage-row__item, .moai-stage-text { font-size: 13px; gap: 8px }
    .aio-chat-sourcecard__name, .aio-chat-sourcecard__time { font-size: 11.5px }
    .aio-chat-sourcecard__title { font-size: 13px }

    /* 답 아래의 안내와 단추 */
    .aio-chat .aio-chat-disclaimer { margin-top: 14px !important; font-size: 11.5px; line-height: 1.4 }
    .aio-chat .aio-chat-msg__footer > .aio-chat-actions { margin: 4px 0 0 -6px !important; gap: 2px }
    .aio-chat .moai-answer-actions__btn { width: 26px; height: 26px }
    .aio-chat .moai-answer-actions__btn svg, .aio-chat .moai-answer-actions__btn dds-icon { width: 17px; height: 17px }

    /* 아직 묻지 않았을 때는 다른 칸처럼 아이콘과 한 줄만 보인다 */
    .aio-chat-home .aio-chat-home__hero, .aio-chat-home .aio-chat-trend, .aio-chat-app-banner { display: none !important }
    .aio-chat .aio-chat-home { justify-content: center !important; align-items: center !important; gap: 10px !important; padding: 24px !important }
    .aio-chat-home::before { content: ''; width: 44px; height: 36px; background: url(${blank.symbol}) center / contain no-repeat }
    .aio-chat-home::after { content: '${blank.hint}'; margin-bottom: 40px; color: var(--soft); font-size: 13px; line-height: 1.4; text-align: center }

    /* 이용약관 줄은 대화 아래에 따로 자리를 준다. 답과 겹치지 않는다 */
    .aio-chat .aio-chat-room__footer { position: relative !important; inset: auto !important; flex: none; padding: 9px 18px 12px }
    .aio-chat .aio-chat-home .aio-chat-home__footer { bottom: 12px }
    .aio-chat-home-footer ul, .aio-chat-home-footer .aio-chat-home-footer__privacy { font-size: 11px }`;

  // 답은 aurora-ui라는 부품 안에 따로 그려져 바깥의 스타일이 닿지 않는다. 줄 간격을 포함한 값이라 덩이 사이는 앱의 값보다 3~4px씩 작다
  const answer = `
    .aurora-ui { --aio-answer-mark: transparent !important }
    .aurora-ui .aurora-block__text { letter-spacing: 0 !important }
    .aurora-ui .aurora-block__text:not(.aurora-block__text--heading, .aurora-block__text--caption) { line-height: 19.5px !important }
    .aurora-ui .aurora-block__text--heading { padding-top: 4px; font-weight: 700 !important; line-height: 1.3 !important }
    .aurora-ui strong { font-weight: 700 !important }
    .aurora-ui .aurora-block + .aurora-block { margin-top: 12px !important }
    .aurora-ui .aurora-block + .aurora-block--text:has(.aurora-block__text--heading) { margin-top: 15px !important }
    .aurora-ui .aurora-block--text:has(.aurora-block__text--heading) + .aurora-block { margin-top: 5px !important }

    .aurora-ui .aurora-textlist, .aurora-ui .aurora-list--bullets {
      --aio-li-size: 13.5px !important; --aio-li-line: 1.44 !important; --aio-li-gap: 3.5px !important; --aio-li-color: var(--ink) !important; --aio-li-strong: var(--ink) !important;
      --aio-li-indent: 13px !important; --aio-answer-dot-left: 1px !important; --aio-dot-size: 4px !important; --aio-dot-radius: 50% !important;
      --aio-dot-fill: var(--tint) !important; --aio-dot-line: 0 !important; --aio-li-number-color: var(--tint) !important }
    .aurora-ui ol.aurora-textlist { --aio-li-indent: 20px !important }
    .aurora-ui ol.aurora-textlist:has(> li:nth-child(10)) { --aio-li-indent: 28px !important }
    .aurora-ui .aurora-textlist > li strong { margin: 0 !important; padding: 0 !important; background: none !important }

    .aurora-ui .aurora-table:not(.aurora-standings__table) { border: 1px solid var(--line) !important; border-radius: 9px; font-size: 12.5px !important; line-height: 1.3 !important; letter-spacing: 0 !important }
    .aurora-ui .aurora-table:not(.aurora-standings__table) :is(th, td) { padding: 6.5px 10px !important; color: var(--ink) !important }
    .aurora-ui .aurora-table:not(.aurora-standings__table) td { font-weight: 400 !important }
    .aurora-ui .aurora-table:not(.aurora-standings__table) thead th { background: var(--inset) !important }
    .aurora-ui .aurora-table thead th:first-child { border-top-left-radius: 8px }
    .aurora-ui .aurora-table thead th:last-child { border-top-right-radius: 8px }

    .aurora-ui .aurora-code { border: 0 !important; border-radius: 9px !important; background: var(--inset) !important }
    .aurora-ui .aurora-code__head { height: 28px !important; padding: 2px 6px 0 12px !important; border: 0 !important; background: none !important }
    .aurora-ui .aurora-code__head * { color: var(--soft) !important; font-size: 11.5px !important; font-weight: 400 !important }
    .aurora-ui .aurora-code__head button { height: 24px !important; padding: 0 6px !important }
    .aurora-ui .aurora-code__body { padding: 4px 12px 12px !important; font: 12px/1.35 ui-monospace, Menlo, monospace !important }

    .aurora-ui .aurora-suggestion { ${all('7px', 'spacing-12')} ${all('13px', 'spacing-16')} ${all('15px', 'radius-24')} ${size(13, 1.3, 'body-md-normal')} }`;

  const style = document.createElement('style');
  style.textContent = page;
  document.documentElement.append(style);

  const done = new WeakSet();
  new MutationObserver(() => document.querySelectorAll('aurora-ui').forEach(e => {
    if (!e.shadowRoot || done.has(e)) return;
    done.add(e);
    const s = document.createElement('style');
    s.textContent = answer;
    e.shadowRoot.append(s);
  })).observe(document.documentElement, { childList: true, subtree: true });
})();
