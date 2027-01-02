import {mkdtemp, mkdir, writeFile, rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {pathToFileURL} from 'node:url';
import {createReaderServer} from '../server/server.mjs';
import {corpusToWebBook, layerTextFor, corpusPassage, webLocatorForSample} from '../tests/locator-handoff-corpus.mjs';

const INIT_HELPERS = () => {
  window.__lh = {
    threshold() {
      const focused = document.body.classList.contains('is-focused');
      const base = focused ? 24 : 80;
      const header = focused ? document.getElementById('reader-rail') : document.getElementById('reading-header');
      return Math.max(base, (header?.getBoundingClientRect().bottom + 8) || 0);
    },
    findProse(passageId, layer, targetLanguage) {
      const passage = document.getElementById(passageId);
      if (!passage) return null;
      return [...passage.querySelectorAll('p[data-reading-layer]')].find(node => layer === 'original'
        ? node.dataset.readingLayer === 'original'
        : node.dataset.readingLayer === 'translation' && node.dataset.variant === layer && (node.dataset.translationTarget || 'zh') === (targetLanguage || 'zh')) || null;
    },
    textNodes(node) {
      const walker = document.createTreeWalker(node, NodeFilter.SHOW_TEXT);
      const rows = []; let position = 0, current;
      while ((current = walker.nextNode())) { rows.push({node: current, start: position, end: position + current.data.length}); position += current.data.length; }
      return {rows, total: position};
    },
    locate(rows, total, offset) {
      if (offset === total && rows.length) { const last = rows.at(-1); return {node: last.node, offset: last.node.data.length}; }
      for (const row of rows) if (offset >= row.start && offset <= row.end) return {node: row.node, offset: Math.min(row.node.data.length, offset - row.start)};
      return null;
    },
    rangeRects(node, offset, length) {
      const {rows, total} = window.__lh.textNodes(node);
      const start = window.__lh.locate(rows, total, offset);
      const end = window.__lh.locate(rows, total, offset + length);
      if (!start || !end) return [];
      const range = document.createRange();
      range.setStart(start.node, start.offset); range.setEnd(end.node, end.offset);
      return [...range.getClientRects()].map(rect => ({top: rect.top, bottom: rect.bottom, left: rect.left, right: rect.right, width: rect.width, height: rect.height})).filter(rect => rect.bottom > rect.top && rect.right > rect.left);
    },
    quoteInfo(range) {
      const node = window.__lh.findProse(range.passageId, range.layer, range.targetLanguage);
      if (!node) return {visible: false, text: null, missing: 'layer'};
      const rects = window.__lh.rangeRects(node, range.offset, range.length);
      const visible = rects.some(rect => rect.bottom > 0 && rect.top < innerHeight && rect.right > 0 && rect.left < innerWidth);
      const text = node.textContent.slice(range.offset, range.offset + range.length);
      const paragraph = document.getElementById(range.passageId)?.getBoundingClientRect();
      return {visible, text, rects: rects.slice(0, 4), paragraphVisible: !!paragraph && paragraph.bottom > 0 && paragraph.top < innerHeight};
    },
    async restoreBatch(items) {
      const results = [];
      for (const item of items) {
        window.scrollTo(0, 0);
        await new Promise(resolve => requestAnimationFrame(resolve));
        try { window.marginaliaReader.restoreAnchor({...item.anchor, contentVersion: item.contentVersion}); }
        catch (error) { results.push({id: item.id, hit: false, error: String(error)}); continue; }
        await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
        const anchor = window.marginaliaReader.getAnchor();
        const quote = window.__lh.quoteInfo(item.range);
        let actualText = null;
        if (anchor?.passageId && Number.isSafeInteger(anchor.layerOffset)) {
          const node = window.__lh.findProse(anchor.passageId, anchor.layer, anchor.targetLanguage || 'zh');
          if (node) actualText = node.textContent.slice(anchor.layerOffset, anchor.layerOffset + (item.quoteLength || 32));
        }
        results.push({id: item.id, hit: quote.visible, textAtRange: quote.text, rects: quote.rects, paragraphVisible: quote.paragraphVisible,
          anchor: anchor ? {layer: anchor.layer, targetLanguage: anchor.targetLanguage || null, layerOffset: anchor.layerOffset ?? null, layerFingerprint: anchor.layerFingerprint ?? null, passageId: anchor.passageId} : null,
          actualText});
      }
      return results;
    }
  };
};

function recordsBody(corpus, patch = {}) {
  return {
    kind: 'marginalia-personal-records', schemaVersion: 3, bookId: corpus.book.bookId, contentVersion: corpus.book.contentVersion,
    comments: [], questions: [], readingSessions: [], readingMilestones: [], position: null,
    sourcePositionOffsets: true, locatorPositions: true, ...patch
  };
}

export async function runBrowserAcceptance({corpus, iosOrigin = null, macOrigin = null, playwrightModule, log = () => {}}) {
  const temp = await mkdtemp(path.join(tmpdir(), 'leafhour-locator-browser-'));
  const serverDir = path.join(temp, 'server');
  await mkdir(serverDir, {recursive: true});
  const book = corpusToWebBook(corpus);
  await writeFile(path.join(serverDir, 'book.json'), JSON.stringify(book));
  const server = await createReaderServer({
    bookPath: path.join(serverDir, 'book.json'), recordsPath: path.join(serverDir, 'records.json'),
    portalDataDir: path.join(serverDir, 'portal'), env: {}, allowLocal: true, sendCode: null,
    chatGenerator: null, companionGenerator: null, introductionGenerator: null
  });
  await new Promise((resolve, reject) => server.listen(0, '127.0.0.1', resolve));
  const base = 'http://127.0.0.1:' + server.address().port;
  const {chromium} = await import(pathToFileURL(playwrightModule).href);
  const browser = await chromium.launch({channel: 'chrome', headless: true});
  const progress = [];
  const recordsState = {body: recordsBody(corpus)};
  try {
    const page = await browser.newPage({viewport: {width: 1200, height: 800}});
    await page.addInitScript(INIT_HELPERS);
    page.on('pageerror', error => log('browser pageerror: ' + String(error.stack || error).slice(0, 600)));
    await page.route('**/api/records', route => route.fulfill({status: 200, contentType: 'application/json', body: JSON.stringify(recordsState.body)}));
    await page.route('**/api/progress', route => {
      const payload = route.request().postDataJSON();
      progress.push(payload);
      route.fulfill({status: 200, contentType: 'application/json', body: JSON.stringify({...payload, revision: (payload.baseRevision || 0) + 1})});
    });
    const ready = async () => {
      await page.waitForFunction(() => document.body.dataset.ready === 'true', null, {timeout: 20000});
    };
    const sampleAnchor = sample => ({...webLocatorForSample(corpus, sample), contentVersion: corpus.book.contentVersion});
    const rangeFor = sample => ({
      passageId: sample.passageId, layer: sample.layer, targetLanguage: sample.targetLanguage || null,
      offset: sample.expectedOffset, length: sample.quote.length
    });
    await page.goto(base + '/read?ui=zh-Hans', {waitUntil: 'domcontentloaded'});
    await ready();
    await page.evaluate(() => {
      for (const [id, value] of [['view-mode', 'parallel'], ['translation-variant', 'literal']]) {
        const node = document.getElementById(id);
        node.value = value; node.dispatchEvent(new Event('change', {bubbles: true}));
      }
    });
    await page.waitForFunction(() => window.marginaliaReader.getState().mode === 'parallel', null, {timeout: 5000});

    const runGroup = async (variant, samples) => {
      await page.evaluate(value => {
        const node = document.getElementById('translation-variant');
        node.value = value; node.dispatchEvent(new Event('change', {bubbles: true}));
      }, variant);
      await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
      const items = samples.map(sample => ({id: sample.id, anchor: sampleAnchor(sample), contentVersion: corpus.book.contentVersion,
        range: rangeFor(sample), quoteLength: sample.quote.length}));
      return await page.evaluate(batch => window.__lh.restoreBatch(batch), items);
    };
    const literalGroup = corpus.sameEdition.filter(sample => sample.layer === 'original' || sample.layer === 'literal');
    const interpretiveGroup = corpus.sameEdition.filter(sample => sample.layer === 'interpretive');
    const literalResults = await runGroup('literal', literalGroup);
    const interpretiveResults = await runGroup('interpretive', interpretiveGroup);
    const byId = new Map([...literalResults, ...interpretiveResults].map(row => [row.id, row]));
    const sameRecords = [];
    let hits = 0, sentCaptured = 0;
    for (const sample of corpus.sameEdition) {
      const result = byId.get(sample.id);
      const text = layerTextFor(corpusPassage(corpus, sample.passageId), sample.layer, sample.targetLanguage || 'zh');
      const hit = !!result?.hit;
      if (hit) hits++;
      const anchor = result?.anchor;
      const captured = !!anchor && anchor.layer === sample.layer && Number.isSafeInteger(anchor.layerOffset) &&
        anchor.layerOffset >= sample.expectedOffset && anchor.layerOffset <= sample.expectedOffset + sample.quote.length;
      if (captured) sentCaptured++;
      sameRecords.push({
        id: sample.id, layer: sample.layer, expectedText: sample.quote, actualText: result?.textAtRange || null,
        actualLayer: anchor?.layer || null, actualOffset: anchor?.layerOffset ?? null, hit, captured, landed: captured,
        syncVersion: corpus.book.contentVersion, recoveryPath: 'direct'
      });
    }
    log('browser same-edition: hits=' + hits + '/90, sender captured=' + sentCaptured + '/90');

    // 30 changed-edition/ambiguity samples: real boot path, prompt notice,
    // recovery click, fallback landing and retained recovery backup.
    const changedRecords = [];
    let changedPrompts = 0, changedFallbacks = 0;
    for (const entry of corpus.changed) {
      recordsState.body = recordsBody(corpus, {position: {...entry.payload, revision: 1, updatedAt: '2027-01-02T00:00:00.000Z'}});
      await page.evaluate(() => localStorage.clear());
      await page.reload({waitUntil: 'domcontentloaded'});
      await ready();
      try {
        await page.waitForFunction(() => { const node = document.getElementById('progress-notice'); return !!node && !node.hidden; }, null, {timeout: 4000});
      } catch {}
      const prompt = await page.evaluate(() => {
        const notice = document.getElementById('progress-notice');
        const style = notice ? getComputedStyle(notice) : null;
        return {visible: !!notice && !notice.hidden && style?.display !== 'none', text: notice?.querySelector('p')?.textContent || '',
          useRemote: !!document.getElementById('progress-use-remote'), keep: !!document.getElementById('progress-keep-here')};
      });
      if (prompt.visible && prompt.useRemote && prompt.keep) changedPrompts++;
      await page.evaluate(() => document.getElementById('progress-use-remote').click());
      await page.waitForFunction(() => document.getElementById('progress-notice').hidden, null, {timeout: 5000});
      await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
      const after = await page.evaluate(entry => {
        const cached = JSON.parse(localStorage.getItem('marginalia-focus-position-v1') || 'null');
        const recovery = JSON.parse(localStorage.getItem('marginalia-focus-position-v1|recovery-v1') || 'null');
        const passageNode = document.getElementById(entry.passageId);
        const passage = passageNode?.getBoundingClientRect();
        const state = window.marginaliaReader.getState();
        const visibleProse = passageNode ? [...passageNode.querySelectorAll('p[data-reading-layer]')].find(node =>
          state.mode === 'en' ? node.dataset.readingLayer === 'original'
            : node.dataset.readingLayer === 'translation' && node.dataset.variant === state.variant) || passageNode : null;
        const quote = window.__lh.quoteInfo({passageId: entry.passageId, layer: entry.layer, targetLanguage: entry.targetLanguage || 'zh',
          offset: entry.expectedOffset, length: entry.quote.length});
        return {cached, recoveryCount: recovery?.positions?.length || 0, backupButton: !!document.getElementById('progress-recovery-backup'),
          passageVisible: !!passage && passage.bottom > 0 && passage.top < innerHeight, quote, state,
          visibleText: visibleProse ? visibleProse.textContent.slice(0, 48) : null,
          anchor: window.marginaliaReader.getAnchor()};
      }, entry);
      let fallback = false, recoveryPath = 'paragraph-fallback', actualText = null, actualOffset = 0;
      if (entry.expectedFallback === 'candidate') {
        const text = layerTextFor(corpusPassage(corpus, entry.passageId), entry.layer, entry.targetLanguage || 'zh');
        actualOffset = after.cached?.layerOffset ?? -1;
        actualText = after.cached?.layerOffset != null ? text.slice(after.cached.layerOffset, after.cached.layerOffset + entry.quote.length) : null;
        fallback = after.cached?.layerOffset === entry.expectedFallbackOffset && after.cached?.layerFingerprint === entry.expectedFingerprint && after.quote.visible;
        recoveryPath = 'context-candidate';
      } else {
        actualOffset = after.cached?.layerOffset ?? 0;
        actualText = after.visibleText;
        fallback = after.passageVisible && after.cached?.layer === undefined;
      }
      const retained = after.recoveryCount > 0;
      if (prompt.visible && fallback && retained) changedFallbacks++;
      changedRecords.push({
        id: entry.id, expectedIssue: entry.expectedIssue, expectedFallback: entry.expectedFallback,
        expectedText: entry.expectedText, actualText, actualOffset, passageVisible: after.passageVisible,
        prompt: prompt.visible ? prompt.text : '', fallback, retained, recoveryPath,
        syncVersion: corpus.book.contentVersion, cachedLayer: after.cached?.layer || null
      });
    }
    log('browser changed: prompts=' + changedPrompts + '/30, fallback+retained=' + changedFallbacks + '/30');

    // Listening handoff from a phone's newer listening locator (both with an
    // older reading position and listening-only) opens the same sentence.
    const listeningSamples = [
      {name: 'with-older-reading', positionSample: corpus.sameEdition[0], listeningSample: corpus.sameEdition.find(s => s.layer === 'interpretive')},
      {name: 'listening-only', positionSample: null, listeningSample: corpus.sameEdition.find(s => s.layer === 'literal')}
    ];
    const listeningRecords = [];
    for (const test of listeningSamples) {
      const listeningSample = test.listeningSample;
      const listeningPayload = {
        ...sampleAnchor(listeningSample),
        revision: 1, observedAt: '2027-01-02T10:00:00.000Z', kind: 'listening'
      };
      const position = test.positionSample ? {...sampleAnchor(test.positionSample), revision: 4, observedAt: '2027-01-02T09:00:00.000Z'} : null;
      recordsState.body = recordsBody(corpus, {position, listeningPosition: listeningPayload});
      await page.evaluate(() => localStorage.clear());
      await page.reload({waitUntil: 'domcontentloaded'});
      await ready();
      const state = await page.evaluate(() => window.marginaliaReader.getState());
      const quote = await page.evaluate(range => window.__lh.quoteInfo(range), rangeFor(listeningSample));
      listeningRecords.push({
        case: test.name, expectedText: listeningSample.quote, actualText: quote.text, visible: quote.visible,
        layer: listeningSample.layer, targetLanguage: listeningSample.targetLanguage, stateMode: state.mode,
        stateVariant: state.variant, stateTarget: state.translationTarget, syncVersion: corpus.book.contentVersion,
        recoveryPath: 'listening-handoff'
      });
    }

    // Switching translation variant maps the same sentence ordinal on the page.
    const literalSample = corpus.sameEdition.find(s => s.id === 'same-002');
    const interpretiveSample = corpus.sameEdition.find(s => s.id === 'same-003');
    recordsState.body = recordsBody(corpus);
    await page.evaluate(() => localStorage.clear());
    await page.reload({waitUntil: 'domcontentloaded'});
    await ready();
    await page.evaluate(() => {
      for (const [id, value] of [['view-mode', 'parallel'], ['translation-variant', 'literal']]) {
        const node = document.getElementById(id); node.value = value; node.dispatchEvent(new Event('change', {bubbles: true}));
      }
    });
    await page.evaluate(() => new Promise(resolve => requestAnimationFrame(resolve)));
    // Restore the literal anchor through the public API, then switch the variant.
    await page.evaluate(({anchor, version}) => { window.marginaliaReader.restoreAnchor({...anchor, contentVersion: version}); },
      {anchor: sampleAnchor(literalSample), version: corpus.book.contentVersion});
    await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
    await page.evaluate(() => {
      const node = document.getElementById('translation-variant');
      node.value = 'interpretive'; node.dispatchEvent(new Event('change', {bubbles: true}));
    });
    await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
    const switchState = await page.evaluate(({literalRange, interpretiveRange}) => ({
      anchor: window.marginaliaReader.getAnchor(),
      state: window.marginaliaReader.getState(),
      literalQuote: window.__lh.quoteInfo(literalRange),
      interpretiveQuote: window.__lh.quoteInfo(interpretiveRange)
    }), {literalRange: rangeFor(literalSample), interpretiveRange: rangeFor(interpretiveSample)});
    const variantSwitch = {
      expectedText: interpretiveSample.quote, literalText: literalSample.quote,
      actualLayer: switchState.anchor?.layer || null, actualOffset: switchState.anchor?.layerOffset ?? null,
      visible: switchState.interpretiveQuote.visible, stateVariant: switchState.state.variant,
      syncVersion: corpus.book.contentVersion, recoveryPath: 'sentence-mapped'
    };

    // Receive payloads produced by the Swift iOS and Mac senders.
    const receiveOrigin = async (origin, key, combo) => {
      if (!origin?.[key]?.length) return [];
      const entries = origin[key];
      const groups = {literal: [], interpretive: [], original: []};
      for (const entry of entries) {
        const sample = corpus.sameEdition.find(s => s.id === entry.sampleId);
        const payload = {...entry.payload, contentVersion: entry.syncVersion || corpus.book.contentVersion};
        groups[sample.layer].push({entry, sample, payload});
      }
      const records = [];
      // original and literal both render in parallel mode with the literal variant.
      await page.evaluate(() => {
        for (const [id, value] of [['view-mode', 'parallel'], ['translation-variant', 'literal']]) {
          const node = document.getElementById(id); node.value = value; node.dispatchEvent(new Event('change', {bubbles: true}));
        }
      });
      await page.evaluate(() => new Promise(resolve => requestAnimationFrame(resolve)));
      const batchGroups = [['literal', [...groups.original, ...groups.literal]], ['interpretive', groups.interpretive]];
      for (const [variant, rows] of batchGroups) {
        if (!rows.length) continue;
        await page.evaluate(value => {
          const node = document.getElementById('translation-variant'); node.value = value; node.dispatchEvent(new Event('change', {bubbles: true}));
        }, variant);
        await page.evaluate(() => new Promise(resolve => requestAnimationFrame(resolve)));
        const items = rows.map(({entry, sample, payload}) => ({id: entry.sampleId + '#' + entry.run, anchor: payload,
          contentVersion: corpus.book.contentVersion, range: rangeFor(sample), quoteLength: entry.expectedText.length}));
        const results = await page.evaluate(batch => window.__lh.restoreBatch(batch), items);
        for (const [index, row] of rows.entries()) {
          const result = results[index];
          const anchor = result?.anchor;
          const landed = !!anchor && anchor.layer === row.sample.layer && Number.isSafeInteger(anchor.layerOffset) &&
            anchor.layerOffset >= row.sample.expectedOffset && anchor.layerOffset <= row.sample.expectedOffset + row.sample.quote.length;
          records.push({
            run: row.entry.run, scenario: row.entry.scenario, sampleId: row.entry.sampleId,
            expectedText: row.entry.expectedText, actualText: result?.textAtRange || result?.actualText || null,
            actualLayer: anchor?.layer || null, actualOffset: anchor?.layerOffset ?? null,
            hit: !!result?.hit, landed, syncVersion: corpus.book.contentVersion, recoveryPath: 'direct'
          });
        }
      }
      records.sort((a, b) => a.run - b.run);
      return records;
    };
    const iosToWeb = await receiveOrigin(iosOrigin, 'ios->web', 'ios->web');
    const macToWeb = await receiveOrigin(macOrigin, 'mac->web', 'mac->web');

    // Wrong-book and wrong-translation payloads must prompt and never be adopted.
    const negativeRecords = [];
    const wrongSamples = corpus.sameEdition.filter(s => s.layer !== 'original').slice(0, 4);
    for (const sample of wrongSamples) {
      for (const kind of ['wrong-book', 'wrong-translation']) {
        const payload = kind === 'wrong-book'
          ? {...sampleAnchor(sample), passageId: 'passage-from-another-book'}
          : {...sampleAnchor(sample), targetLanguage: 'ja'};
        recordsState.body = recordsBody(corpus, {position: {...payload, revision: 1, updatedAt: '2027-01-02T00:00:00.000Z'}});
        await page.evaluate(() => localStorage.clear());
        await page.reload({waitUntil: 'domcontentloaded'});
        await ready();
        try {
          await page.waitForFunction(() => { const node = document.getElementById('progress-notice'); return !!node && !node.hidden; }, null, {timeout: 4000});
        } catch {}
        const prompt = await page.evaluate(() => {
          const notice = document.getElementById('progress-notice');
          return {visible: !!notice && !notice.hidden, text: notice?.querySelector('p')?.textContent || ''};
        });
        if (await page.locator('#progress-use-remote').count()) {
          await page.evaluate(() => document.getElementById('progress-use-remote').click());
          try { await page.waitForFunction(() => document.getElementById('progress-notice').hidden, null, {timeout: 4000}); } catch {}
        }
        await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
        const after = await page.evaluate(sample => {
          const cached = JSON.parse(localStorage.getItem('marginalia-focus-position-v1') || 'null');
          const state = window.marginaliaReader.getState();
          return {cached, state, forgedPresent: !!document.getElementById('passage-from-another-book'),
            quote: window.__lh.quoteInfo({passageId: sample.passageId, layer: sample.layer, targetLanguage: 'ja',
              offset: sample.expectedOffset, length: sample.quote.length})};
        }, sample);
        const adopted = kind === 'wrong-book'
          ? after.forgedPresent || after.cached?.passageId === 'passage-from-another-book'
          : after.cached?.targetLanguage === 'ja' && after.cached?.layer === sample.layer && after.cached?.layerOffset === sample.expectedOffset;
        negativeRecords.push({
          kind, sampleId: sample.id, prompted: prompt.visible, prompt: prompt.text,
          adopted, stateTarget: after.state.translationTarget, cachedPassageId: after.cached?.passageId || null,
          cachedLayer: after.cached?.layer || null, cachedTargetLanguage: after.cached?.targetLanguage || null,
          syncVersion: corpus.book.contentVersion, recoveryPath: prompt.visible ? 'prompt-refused-forged-target' : 'no-prompt'
        });
      }
    }
    await rm(temp, {recursive: true, force: true}).catch(() => {});
    return {
      sameEdition: {total: corpus.sameEdition.length, hits, senderCaptured: sentCaptured, records: sameRecords},
      changed: {total: corpus.changed.length, prompted: changedPrompts, fallbacks: changedFallbacks, records: changedRecords},
      listening: listeningRecords, variantSwitch,
      iosToWeb, macToWeb, negatives: negativeRecords
    };
  } finally {
    await browser.close();
    await new Promise(resolve => server.close(resolve));
    await rm(temp, {recursive: true, force: true}).catch(() => {});
  }
}
