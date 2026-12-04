import {targetMatchesSource} from './translation-target.mjs';
import {hasDualDrafts} from './translation-state.mjs';

const nextPages = 5;
const workers = 2;
const isTranslationMode = mode => mode === 'parallel' || mode === 'zh';
const knownTitle = (chapter, target) => chapter.titleTranslations?.[target]?.trim();
const activeTranslation = (row, language) => language === 'zh'
  ? row?.translations
  : row?.translationsByLanguage?.[language];

export function readerTranslationWindow({rows, start, extent, end}) {
  if (!Number.isFinite(extent) || extent <= 0) return {current: [], ahead: [], remaining: 0};
  const boundary = start + (1 + nextPages) * extent;
  const intersects = (fragments, lower, upper) =>
    fragments.some(rect => rect.end > lower && rect.start < upper);
  const current = rows.filter(row => intersects(row.fragments, start, start + extent)).map(row => row.id);
  const visible = new Set(current);
  return {
    current,
    ahead: rows.filter(row => !visible.has(row.id) &&
      intersects(row.fragments, start + extent, boundary)).map(row => row.id),
    remaining: Math.max(0, Math.min(nextPages * extent, boundary - end))
  };
}

function passageRects(root, paged) {
  return Array.from(root.querySelectorAll('.passage[data-id]'), node => ({
    id: node.dataset.id,
    fragments: [...node.getClientRects()].filter(rect => rect.width > 0 && rect.height > 0)
      .map(rect => paged ? {start: rect.left, end: rect.right} : {start: rect.top, end: rect.bottom})
  }));
}

function modeWindow(reader, window) {
  const layout = reader.translationLayout();
  const {root, paged, top, lastChapterId} = layout;
  const start = paged?.bounds.left ?? top;
  const extent = paged?.step ?? Math.max(1, (window.visualViewport?.height || window.innerHeight) - start);
  const end = paged ? start + (paged.count - paged.page) * extent : root.getBoundingClientRect().bottom;
  return {
    ...readerTranslationWindow({rows: passageRects(root, paged), start, extent, end}),
    paged, width: root.getBoundingClientRect().width, lastChapterId, layout
  };
}

function measureChapter(chapter, {width, paged, layout}, remaining, document, window) {
  const probe = document.createElement('div');
  probe.inert = true;
  probe.setAttribute('aria-hidden', 'true');
  Object.assign(probe.style, {position: 'fixed', top: '0', left: '-100000px', visibility: 'hidden',
    pointerEvents: 'none', width: width + 'px'});
  if (paged) {
    const style = window.getComputedStyle(layout.root);
    Object.assign(probe.style, {height: paged.bounds.height + 'px',
      columnCount: style.columnCount, columnGap: style.columnGap, columnFill: 'auto'});
  }
  const body = layout.measure(chapter);
  if (paged) body.dataset.first = 'true';
  probe.append(body);
  layout.page.append(probe);
  try {
    const rect = probe.getBoundingClientRect(), start = paged ? rect.left : rect.top;
    const rows = passageRects(probe, paged);
    const end = paged ? Math.max(0, ...rows.flatMap(row => row.fragments.map(item => item.end - start))) : rect.height;
    const length = paged ? Math.max(1, Math.ceil(end / paged.step)) * paged.step : end;
    const ids = rows.filter(row => row.fragments.some(item => item.start < start + remaining && item.end > start))
      .map(row => row.id);
    return {length, ids};
  } finally { probe.remove(); }
}

async function modeAhead(reader, scope, signal, document, window) {
  const book = reader.getBook();
  const last = book.chapters.findIndex(chapter => chapter.id === scope.lastChapterId);
  let remaining = scope.remaining;
  const ids = [...scope.ahead];
  for (const chapter of book.chapters.slice(last + 1)) {
    if (remaining <= 0 || signal.aborted || reader.getBook() !== book) break;
    try { await scope.layout.ensure(chapter.id); }
    catch { break; } // Retain the already measured portion if a following chapter cannot be read.
    if (signal.aborted || reader.getBook() !== book) break;
    const next = measureChapter(chapter, scope, remaining, document, window);
    remaining -= Math.max(1, next.length);
    ids.push(...next.ids);
  }
  return ids;
}

function translationPaint(document, getReader) {
  const ready = new Set();
  let painted = new Set();
  function working(active) {
    for (const id of new Set([...painted, ...active])) {
      const node = document.getElementById(id);
      if (!node) continue;
      if (active.has(id)) node.setAttribute('aria-busy', 'true');
      else node.removeAttribute('aria-busy');
      node.classList.toggle('mode-translation-working', active.has(id));
    }
    painted = new Set(active);
  }
  function refresh() {
    if (!ready.size) return;
    const reader = getReader(), layout = reader?.translationLayout();
    if (!layout?.canPaint()) return;
    const nodes = [...ready].flatMap(id => document.getElementById(id) || []);
    ready.clear();
    if (reader.getState().mode === 'en' || !nodes.length) return;
    const place = layout.reflow();
    for (const node of nodes) {
      layout.fill(node);
      const text = node.querySelector('p[data-reading-layer="translation"]');
      if (!text) continue;
      text.classList.add('mode-translation-arriving');
      text.addEventListener('animationend', () => text.classList.remove('mode-translation-arriving'), {once: true});
    }
    layout.restore(place);
  }
  function apply(reader, {language, result, chapterId}) {
    const layout = reader.translationLayout(), book = reader.getBook();
    if (chapterId) {
      const chapter = book.chapters.find(item => item.id === chapterId);
      if (originalChapterTitle(chapter) !== result.original) return;
      const place = layout.reflow();
      chapter.titleTranslations = {...chapter.titleTranslations, [language]: result.translations.interpretive.text};
      layout.refreshTranslatedTitles();
      layout.restore(place);
      return;
    }
    const passage = reader.modeTranslationPassage(result.id);
    if (!passage || passage.original !== result.original) return;
    const row = book.sections.filter(section => section.chapterId === passage.chapterId)
      .flatMap(section => section.paragraphs).find(item => item.id === result.id);
    if (!row) return;
    if (language === 'zh') {
      row.translations = passage.translations = {...passage.translations, ...result.translations};
    } else {
      row.translationsByLanguage = passage.translationsByLanguage = {...passage.translationsByLanguage,
        [language]: {...passage.translationsByLanguage?.[language], ...result.translations}};
    }
    layout.invalidate();
    if (document.getElementById(result.id)) { ready.add(result.id); refresh(); }
  }
  return {working, refresh, apply, clear: () => ready.clear()};
}

const canTranslatePassage = row => row && row.kind !== 'source_heading' && !row.unloaded &&
  typeof row.original === 'string' && row.original.trim() && !/^\s*(?:(?:\*\s*){3,}|(?:·\s*){3,})$/.test(row.original);

function passageTasks(snapshot, ids, lookup) {
  return [...new Set(ids)].flatMap(id => {
    const row = lookup(id), existing = activeTranslation(row, snapshot.target);
    return canTranslatePassage(row) && !existing?.[snapshot.variant]?.text?.trim()
      ? [{id, original: row.original}]
      : [];
  });
}

function originalChapterTitle(chapter) {
  const title = chapter?.title;
  return chapter?.titleOriginal || (typeof title === 'string' ? title : title?.en || title?.zh);
}

function titleTasks(snapshot) {
  return snapshot.book.chapters.flatMap(chapter => {
    const title = originalChapterTitle(chapter);
    return title && !knownTitle(chapter, snapshot.target)
      ? [{id: 'chapter-title:' + chapter.id, original: title, chapterId: chapter.id}]
      : [];
  });
}

// Each phase shares one queue. An uncached current result is delivered before
// waiting on the whole phase, while neither later pages nor headings can
// occupy a slot ahead of the visible page.
export async function translateReaderPhase({units, signal, send, working = () => {}}) {
  let next = 0;
  const worker = async () => {
    while (!signal.aborted && next < units.length) {
      const unit = units[next++];
      working(unit, true);
      try { await send(unit); }
      finally { working(unit, false); }
    }
  };
  await Promise.allSettled(Array.from({length: Math.min(workers, units.length)}, worker));
}

export function mountModeTranslation({
  document, window, session, getReader, request, loadDisclosure, t, onLocaleChange,
  privacyHref, readerTools, focusableTrigger, overlayOpen, canWrite = () => true,
  getWindow = reader => modeWindow(reader, window),
  getAhead = (reader, scope, signal) => modeAhead(reader, scope, signal, document, window),
  paint = translationPaint(document, getReader)
}) {
  let armed = false, disposed = false, approved = false, controller, scheduled, latest;
  let gestureUntil = 0;
  const meter = session?.billing?.enabled === true && session.billing.usagePolicy !== 'beta';
  const active = new Set();
  const cancel = () => {
    controller?.abort();
    controller = undefined;
    latest = undefined;
    active.clear();
    paint.working(active);
  };
  function stop() {
    armed = approved = false;
    delete document.body.dataset.modeTranslationArmed;
    clearTimeout(scheduled);
    cancel();
    paint.clear();
  }
  function buildSnapshot() {
    const reader = getReader(), book = reader?.getBook(), state = reader?.getState();
    if (!book || !isTranslationMode(state?.mode) || !canWrite() ||
        targetMatchesSource(state.translationTarget, book.sourceLanguage)) return null;
    const scope = getWindow(reader);
    if (!scope?.current.length) return null;
    return {reader, book, state, scope, target: state.translationTarget, variant: state.variant};
  }
  async function run(snapshot, opener, explicit, pending) {
    const {reader, book, target, scope} = snapshot;
    const {signal} = pending;
    const isCurrent = () => !signal.aborted && armed && reader.getBook() === book &&
      reader.getOwner() === session.user.id && isTranslationMode(reader.getState().mode) &&
      reader.getState().translationTarget === target;
    const lookup = id => reader.modeTranslationPassage(id);
    const current = passageTasks(snapshot, scope.current, lookup);
    const directory = titleTasks(snapshot);
    const future = async () => passageTasks(snapshot, await getAhead(reader, scope, signal), lookup)
      .filter(unit => !scope.current.includes(unit.id));
    const disclosure = await loadDisclosure();
    if (!isCurrent()) return;
    disclosure.ensureTranslationStyles?.(document);
    let ahead;
    if (meter) {
      ahead = await future();
      if (!isCurrent()) return;
      const units = current.length + ahead.length + directory.length;
      if (!units) return;
      const price = session.billing.prices?.translation, scale = session.billing.unitsPerPoint;
      if (!explicit || !Number.isSafeInteger(price) || price <= 0 || !Number.isSafeInteger(scale) ||
          scale <= 0 || !window.confirm(t('translation.mode.charges', {points: units * price / scale}))) return;
    }

    const authorize = async () => {
      if (!isCurrent()) return false;
      if (approved) return true;
      const result = await disclosure.acknowledgeTranslation({
        scope: {owner: session.user.id, bookId: book.bookId, contentVersion: book.contentVersion,
          policy: 'current-page-next-five-and-contents-no-notes:v1'},
        signal, isCurrent, document, opener, t, onLocaleChange, privacyHref,
        readerTools, focusableTrigger, overlayOpen, copy: 'translation.mode.disclosure'
      });
      if (isCurrent() && result) approved = true;
      return !!(isCurrent() && result);
    };
    let consentRequest;
    let denied = false;
    const send = async unit => {
      if (denied || !isCurrent()) return;
      try {
        const protocol = disclosure;
        if (!isCurrent()) return;
        const intent = session.billing?.enabled === true
          ? protocol.translationIntent({owner: session.user.id, bookId: book.bookId,
            contentVersion: book.contentVersion, passageId: unit.id, targetLanguage: target, fillMissing: true})
          : null;
        const body = {id: intent?.id || window.crypto.randomUUID(), passageId: unit.id,
          contentVersion: book.contentVersion, targetLanguage: target, fillMissing: true};
        const post = promptConsent => request('/api/translate', {
          method: 'POST', headers: {'Content-Type': 'application/json'}, body: JSON.stringify(body),
          signal, promptConsent, ...(meter ? {creditConfirm: () => isCurrent()} : {})
        });
        let response = await post(false);
        if (response.status === 428 && explicit && isCurrent() && !denied) {
          if (consentRequest) {
            await consentRequest;
            if (isCurrent() && !denied) response = await post(false);
          } else {
            consentRequest = post(true).then(result => {
              if (result.status === 428) denied = true;
              return result;
            });
            response = await consentRequest;
          }
        }
        if ([401, 402, 403, 428].includes(response.status)) denied = true;
        const result = await response.json();
        if (intent && protocol.knownTerminal(result)) intent.clear();
        if (!response.ok || !hasDualDrafts(result) || result.id !== unit.id || result.original !== unit.original) return;
        intent?.clear();
        if (isCurrent()) paint.apply(reader, {language: target, result, chapterId: unit.chapterId});
      } catch {
        // Keep the original and any previously delivered results readable.
        // An uncertain paid request retains its original receipt identity.
      }
    };
    if (current.length) {
      if (!await authorize()) return;
      await translateReaderPhase({units: current, signal, send, working: (unit, running) => {
        if (signal.aborted || controller !== pending) return;
        if (running) active.add(unit.id);
        else active.delete(unit.id);
        paint.working(active);
      }});
    }
    if (!isCurrent() || denied) return;
    ahead ??= await future();
    if (!isCurrent() || (!ahead.length && !directory.length) || !await authorize()) return;
    await translateReaderPhase({units: [...ahead, ...directory], signal, send});
  }
  function start({opener, explicit = false} = {}) {
    if (!armed || disposed || document.hidden || !session?.user || !session.translationAvailable) return;
    const snapshot = buildSnapshot();
    if (!snapshot || meter && !explicit) return;
    const {scope, target, variant} = snapshot;
    const key = JSON.stringify([target, variant, scope.current]);
    if (latest === key && (!explicit || controller)) return;
    cancel();
    latest = key;
    const pending = controller = new AbortController();
    void run(snapshot, opener, explicit, pending).catch(() => {}).finally(() => {
      if (controller === pending) controller = undefined;
    });
  }
  const nav = () => {
    if (!armed || meter) return;
    clearTimeout(scheduled);
    scheduled = setTimeout(() => start(), 180);
  };
  const activate = event => {
    if (!isTranslationMode(event.detail?.mode)) { stop(); return; }
    if (!session?.user || !session.translationAvailable || !canWrite()) return;
    armed = true;
    document.body.dataset.modeTranslationArmed = 'true';
    start({opener: event.detail.opener, explicit: true});
  };
  const scrollIntent = event => {
    if (!event.isTrusted || event.target?.closest?.('dialog,[data-reader-tools]')) return;
    if (event.type === 'keydown' && !['ArrowUp', 'ArrowDown', 'PageUp', 'PageDown', ' ', 'Home', 'End'].includes(event.key)) return;
    gestureUntil = Date.now() + 600;
  };
  const scroll = () => { if (Date.now() <= gestureUntil) nav(); };
  const state = () => { if (!isTranslationMode(getReader()?.getState?.()?.mode)) stop(); };
  const target = () => { cancel(); paint.clear(); nav(); };
  const repaint = () => queueMicrotask(() => { if (!disposed) paint.refresh(); });
  const visibility = () => { if (document.hidden) cancel(); else nav(); };
  const dispose = () => {
    if (disposed) return;
    disposed = true;
    stop();
    for (const [event, handler] of events) document.removeEventListener(event, handler);
    for (const event of scrollEvents) document.removeEventListener(event, scrollIntent);
    window.removeEventListener('scroll', scroll);
  };
  const events = [
    ['reader:translation-mode', activate], ['reader:translation-target', target], ['reader:opening', stop],
    ['reader:chapter', nav], ['reader:page', nav], ['reader:jump', nav], ['reader:layout', state],
    ['reader:selection-end', repaint], ['selectionchange', repaint],
    ['reader:session-changed', dispose], ['visibilitychange', visibility]
  ];
  const scrollEvents = ['wheel', 'touchmove', 'keydown'];
  for (const [event, handler] of events) document.addEventListener(event, handler);
  for (const event of scrollEvents) document.addEventListener(event, scrollIntent, {passive: true});
  window.addEventListener('scroll', scroll, {passive: true});
  return {dispose, activate};
}
