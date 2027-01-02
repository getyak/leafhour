import {sha256Hex, readingContextForOffset} from '../app/reading-locator.mjs';

// Deterministic synthetic corpus for the Locator v2 handoff acceptance. Every
// passage is synthetic test content; no user book or reading record is used.

const CHINESE_WORDS = ['港口', '灯笼', '渡船', '果园', '书房', '钟楼', '花园', '集市', '石桥', '山谷'];
const ENGLISH_WORDS = ['harbor', 'lantern', 'ferry', 'orchard', 'library', 'clocktower', 'garden', 'market', 'bridge', 'valley'];

function longPassage(i) {
  const n = i + 1, en = ENGLISH_WORDS[i % ENGLISH_WORDS.length], zh = CHINESE_WORDS[i % CHINESE_WORDS.length];
  return {
    original: [
      `In the quiet ${en} of passage ${n}, the morning fog drifts slowly past the old stone wall.`,
      `A traveler paused beside the wooden gate and listened to the distant bells 🏮 while counting every breath.`,
      `The keeper of the records wrote each observation in a narrow notebook, noting the light, the wind, and the shape of every cloud.`,
      `By noon the market had filled with voices, and the smell of warm bread carried across the square toward the river.`,
      `When evening arrived, the lamps along the bridge were lit one by one, and the water below reflected a long ribbon of gold.`
    ],
    literal: [
      `在第${n}篇安静的${zh}里，晨雾缓缓掠过古老的石墙。`,
      `一位旅人停在木门外，数着呼吸，聆听远处的钟声🏮。`,
      `记录员把每一次观察写进窄窄的笔记本，记下光线、风，以及每一朵云的形状。`,
      `到了正午，集市里挤满人声，热面包的香气越过广场飘向河边。`,
      `傍晚来临时，桥边的灯一盏盏亮起，桥下的水面映出一条长长的金带。`
    ],
    interpretive: [
      `第${n}段写的是清晨的${zh}，雾气贴着旧石墙缓慢移动。`,
      `有人在木门边停下，一边数着呼吸，一边听远方的钟声🏮。`,
      `另一个人把这些景象记在随身的小本子里：天色、风声和云的轮廓。`,
      `中午的广场很热闹，面包香从铺子一路飘到河岸。`,
      `入夜前，桥上灯火次第亮起，水面像铺开了一条金色的带子。`
    ],
    targetIndex: 2
  };
}

function reflowPassage(i) {
  const n = i + 1, en = ENGLISH_WORDS[i % ENGLISH_WORDS.length], zh = CHINESE_WORDS[i % CHINESE_WORDS.length];
  return {
    original: [
      `Across the wide wooden bridge near the ${en}, the evening wind carried the sound of a single bell far over the sleeping fields.`,
      `She opened the narrow letter beside the window 🚆 of passage ${n}, reading every careful line twice before folding it into the blue envelope.`,
      `The route along the river bends past the mill, through the orchard, and up the hill where the old watchtower keeps its silent watch over the valley.`,
      `Near the end of the street a small bookshop glowed behind rain-streaked glass, its shelves holding stories that had waited patiently for many winters.`
    ],
    literal: [
      `在第${n}篇的${zh}旁，宽阔的木桥横跨河面，晚风把一声钟响送过沉睡的田野。`,
      `她在窗边展开那封短短的信🚆，把每一行字仔细读了两遍，才重新折进蓝色信封。`,
      `沿河的路线绕过磨坊，穿过果园，再爬上那座旧瞭望塔默默守望的山坡。`,
      `街道尽头的小书店在雨痕斑驳的玻璃后亮着灯，书架上放着等了许多个冬天的故事。`
    ],
    interpretive: [
      `${zh}附近的木桥很宽，黄昏的风把孤独的钟声吹向远处的田野。`,
      `窗边的她拆开信读了两遍🚆，随后把它叠好放回蓝色的信封。`,
      `顺着河走会经过磨坊和果园，再往上就是那座沉默的旧塔。`,
      `雨点划过街角书店的玻璃，店里的旧故事像是一直在等待来客。`
    ],
    targetIndex: 1
  };
}

function repeatedPassage(i) {
  const n = i + 1, en = ENGLISH_WORDS[i % ENGLISH_WORDS.length], zh = CHINESE_WORDS[i % CHINESE_WORDS.length];
  const repeatedEn = 'The bell rang across the quiet harbor.';
  const repeatedZh = '钟声在安静的港口回荡。';
  const repeatedInterpretive = '港口上空又响起了钟声。';
  return {
    original: [
      `At dawn in passage ${n} the fishing boats returned with silver nets and tired crews near the ${en}.`,
      repeatedEn,
      `Outside the bakery a child dropped a warm loaf and laughed. 🏮`,
      repeatedEn,
      `In the workshop the clockmaker oiled a tiny brass wheel beside the ${en}.`,
      repeatedEn,
      `Before dusk the lighthouse keeper climbed the spiral stairs.`
    ],
    literal: [
      `第${n}篇的清晨，渔船带着银色的网和疲惫的船员回到${zh}。`,
      repeatedZh,
      `面包店外，一个孩子掉了热面包，忍不住笑了。🏮`,
      repeatedZh,
      `作坊里，钟表匠给一枚小小的铜轮上油，旁边是${zh}。`,
      repeatedZh,
      `黄昏之前，灯塔看守人沿着旋转楼梯向上走去。`
    ],
    interpretive: [
      `第${n}天刚亮，满载而归的渔船驶进${zh}。`,
      repeatedInterpretive,
      `面包铺旁有个孩子掉了面包，却笑出了声。🏮`,
      repeatedInterpretive,
      `工坊里的匠人正在擦亮一只铜轮，${zh}的午后就快到了。`,
      repeatedInterpretive,
      `暮色降临前，守塔的人慢慢爬上盘旋的台阶。`
    ],
    targetOccurrence: 2,
    repeatedQuotes: {original: repeatedEn, literal: repeatedZh, interpretive: repeatedInterpretive}
  };
}

function basePassage(index) {
  const profile = index < 10 ? 'long-paragraph' : index < 20 ? 'reflow' : 'repeated-sentence';
  const template = profile === 'long-paragraph' ? longPassage(index) : profile === 'reflow' ? reflowPassage(index) : repeatedPassage(index);
  return {
    id: 'p' + String(index + 1).padStart(3, '0'),
    chapterId: 'ch01',
    targetLanguage: 'zh',
    profile,
    original: template.original.join(' '),
    literal: template.literal.join(' '),
    interpretive: template.interpretive.join(' '),
    template
  };
}

function changedBookPassage(index) {
  const n = index + 1;
  return {
    id: 'c' + String(n).padStart(3, '0'),
    chapterId: 'ch01',
    targetLanguage: 'zh',
    original: `Versioned passage ${n} opens with a calm sentence. A second line records the river and the bridge near the ${ENGLISH_WORDS[index % 10]}.`,
    literal: `版本段落${n}以平静的一句开头。第二句记下河流与${CHINESE_WORDS[index % 10]}旁的桥。`,
    interpretive: `第${n}版的段落从从容容起笔。随后写河与${CHINESE_WORDS[index % 10]}边上的桥。`
  };
}

export function layerTextFor(resource, layer, targetLanguage = 'zh') {
  if (layer === 'original') return resource.original;
  if (!['literal', 'interpretive'].includes(layer)) return null;
  return targetLanguage === 'zh' ? resource[layer] : null;
}

export function locateOccurrence(text, quote, occurrence = 1) {
  if (typeof text !== 'string' || typeof quote !== 'string' || !quote) return -1;
  let from = 0, found = -1;
  for (let n = 0; n < occurrence; n++) {
    found = text.indexOf(quote, from);
    if (found < 0) return -1;
    from = found + 1;
  }
  return found;
}

export function locatorPayload({ chapterId, passageId, contentVersion, layer, targetLanguage, layerOffset, layerFingerprint, context, mode, variant, offset = 0, withinParagraph = 0 }) {
  return {
    chapterId, passageId, contentVersion, offset, withinParagraph, mode, variant,
    locatorVersion: 2, layer,
    ...(targetLanguage ? {targetLanguage} : {}),
    layerOffset, layerFingerprint, context: {before: context.before, after: context.after}
  };
}

function sampleTarget(passage, layer) {
  const text = layerTextFor(passage, layer);
  const template = passage.template;
  if (template) {
    if (layer === 'original' || layer === 'literal' || layer === 'interpretive') {
      const repeated = template.repeatedQuotes?.[layer];
      if (repeated) return { text, quote: repeated, occurrence: template.targetOccurrence };
      return { text, quote: template[layer][template.targetIndex], occurrence: 1 };
    }
  }
  return { text, quote: null, occurrence: 1 };
}

export function buildLocatorCorpus() {
  const bookId = 'locator-handoff-book', contentVersion = 'handoff-v1';
  const samePassages = Array.from({length: 30}, (_, index) => basePassage(index));
  const changedPassages = Array.from({length: 30}, (_, index) => changedBookPassage(index));
  const passages = [...samePassages, ...changedPassages].map(p => ({id: p.id, chapterId: p.chapterId, original: p.original, literal: p.literal, interpretive: p.interpretive}));
  const sameEdition = [];
  for (const [index, passage] of samePassages.entries()) {
    for (const layer of ['original', 'literal', 'interpretive']) {
      const {text, quote, occurrence} = sampleTarget(passage, layer);
      const expectedOffset = locateOccurrence(text, quote, occurrence);
      if (expectedOffset < 0) throw Error('Missing sample quote for ' + passage.id + '/' + layer);
      const targetLanguage = layer === 'original' ? null : 'zh';
      const context = readingContextForOffset(text, expectedOffset);
      sameEdition.push({
        id: `same-${String(sameEdition.length + 1).padStart(3, '0')}`,
        passageId: passage.id, layer, targetLanguage, quote, occurrence,
        profile: passage.profile, expectedOffset, expectedFingerprint: sha256Hex(text), expectedContext: context,
        baseIndex: index
      });
    }
  }
  const changed = [];
  const addChanged = (spec) => {
    const entry = {id: `change-${String(changed.length + 1).padStart(3, '0')}`, ...spec};
    changed.push(entry);
  };
  // 10 edition mismatches: locator fields match the current passage, only the
  // stored contentVersion is the previous edition.
  for (let i = 0; i < 10; i++) {
    const passage = changedPassages[i];
    const layer = i % 3 === 0 ? 'original' : i % 3 === 1 ? 'literal' : 'interpretive';
    const targetLanguage = layer === 'original' ? null : 'zh';
    const text = layerTextFor(passage, layer);
    const quote = layer === 'original' ? 'second line records' : layer === 'literal' ? '第二句记下' : '随后写河';
    const offset = text.indexOf(quote);
    const context = readingContextForOffset(text, offset);
    const payload = locatorPayload({
      chapterId: passage.chapterId, passageId: passage.id, contentVersion: 'handoff-v0',
      layer, targetLanguage, layerOffset: offset, layerFingerprint: sha256Hex(text), context,
      mode: layer === 'original' ? 'en' : 'zh', variant: layer === 'original' ? 'literal' : layer
    });
    addChanged({kind: 'version_changed', expectedIssue: 'version_changed', expectedFallback: 'paragraph',
      expectedFallbackOffset: 0, passageId: passage.id, layer, targetLanguage, quote, expectedOffset: offset,
      expectedText: quote, expectedFingerprint: sha256Hex(text), expectedContext: context, payload, currentVersion: contentVersion});
  }
  // 5 changed translations with one matching context candidate in the current text.
  for (let i = 0; i < 5; i++) {
    const passage = changedPassages[10 + i];
    const layer = i % 2 === 0 ? 'literal' : 'interpretive';
    const targetLanguage = 'zh';
    const text = layerTextFor(passage, layer);
    const quote = layer === 'literal' ? '第二句记下' : '随后写河';
    const offset = text.indexOf(quote);
    const context = readingContextForOffset(text, offset);
    const oldText = text + ' 旧版附言：末尾多出几句不再出现的话。';
    const payload = locatorPayload({
      chapterId: passage.chapterId, passageId: passage.id, contentVersion,
      layer, targetLanguage, layerOffset: offset, layerFingerprint: sha256Hex(oldText), context,
      mode: 'zh', variant: layer
    });
    addChanged({kind: 'translation_changed', expectedIssue: 'translation_changed', expectedFallback: 'candidate',
      expectedFallbackOffset: offset, passageId: passage.id, layer, targetLanguage, quote, expectedOffset: offset,
      expectedText: quote, expectedFingerprint: sha256Hex(text), expectedContext: context, payload, currentVersion: contentVersion});
  }
  // 5 changed translations with no matching context: fall back to the paragraph.
  for (let i = 0; i < 5; i++) {
    const passage = changedPassages[15 + i];
    const layer = i % 2 === 0 ? 'literal' : 'interpretive';
    const targetLanguage = 'zh';
    const text = layerTextFor(passage, layer);
    const oldText = `旧译本第${i + 1}段的内容已经完全不同。旧的上下文不会出现在新的译本里。`;
    const quote = '完全不同';
    const oldOffset = oldText.indexOf(quote);
    const context = readingContextForOffset(oldText, oldOffset);
    const payload = locatorPayload({
      chapterId: passage.chapterId, passageId: passage.id, contentVersion,
      layer, targetLanguage, layerOffset: oldOffset, layerFingerprint: sha256Hex(oldText), context,
      mode: 'zh', variant: layer
    });
    addChanged({kind: 'translation_changed', expectedIssue: 'translation_changed', expectedFallback: 'paragraph',
      expectedFallbackOffset: 0, passageId: passage.id, layer, targetLanguage, quote, expectedOffset: oldOffset,
      expectedText: oldText, expectedFingerprint: sha256Hex(text), expectedContext: context, payload, currentVersion: contentVersion});
  }
  // 10 ambiguous contexts: the stored fingerprint matches the current book,
  // but the context appears twice and the stored offset matches neither.
  for (let i = 0; i < 10; i++) {
    const passage = changedPassages[20 + i];
    const layer = i % 2 === 0 ? 'literal' : 'interpretive';
    const targetLanguage = 'zh';
    let quote, expectedAmbiguityCandidates, currentText;
    if (layer === 'literal') {
      const prefix = '在长长的前言里，我们把场景慢慢铺开，写下港口清晨的潮声与远处山影。';
      quote = '目标句在重复段落中出现了两次。';
      const suffix = '随后作者继续描写街巷里逐渐亮起的灯光，以及行人缓慢走过石板的脚步声，还有远处传来的钟声，直到夜色深沉。';
      const block = prefix + quote + suffix;
      currentText = block + block + '结尾不同。';
      expectedAmbiguityCandidates = [prefix.length, block.length + prefix.length];
    } else {
      const prefix = '这一段先用很长的铺垫说明夜色如何降临，又写到窗外的灯火和远处的船影渐渐清晰起来。';
      quote = '同一段上下文在这里完整地重复了一次。';
      const suffix = '接着叙述者放缓脚步，把目光移向河岸边的旧仓库和门前堆放的木箱，还有风里摇晃的灯笼，直到天色彻底暗下来。';
      const block = prefix + quote + suffix;
      currentText = block + block + '收束不同。';
      expectedAmbiguityCandidates = [prefix.length, block.length + prefix.length];
    }
    passage[layer] = currentText;
    const text = currentText;
    const fingerprint = sha256Hex(text);
    const targetOffset = expectedAmbiguityCandidates[0];
    const context = readingContextForOffset(text, targetOffset);
    const payload = locatorPayload({
      chapterId: passage.chapterId, passageId: passage.id, contentVersion,
      layer, targetLanguage, layerOffset: 0, layerFingerprint: fingerprint, context,
      mode: 'zh', variant: layer
    });
    addChanged({kind: 'ambiguous_context', expectedIssue: 'ambiguous_context', expectedFallback: 'paragraph',
      expectedFallbackOffset: 0, passageId: passage.id, layer, targetLanguage, quote, expectedOffset: targetOffset,
      expectedText: quote, expectedFingerprint: fingerprint, expectedContext: context, payload, currentVersion: contentVersion,
      expectedCandidates: expectedAmbiguityCandidates});
  }
  // Ambiguity passages were modified after the initial list was captured, so
  // rebuild the book passages from the current passage objects.
  for (const raw of [...samePassages, ...changedPassages]) {
    const row = passages.find(p => p.id === raw.id);
    row.original = raw.original; row.literal = raw.literal; row.interpretive = raw.interpretive;
  }
  // Recompute expected fingerprints/candidates for ambiguity cases now that the
  // current translation text is final (already computed above from final text).

  const combos = ['web->ios', 'web->mac', 'ios->web', 'ios->mac', 'mac->web', 'mac->ios'];
  const directed = {};
  const byProfile = profile => sameEdition.filter(s => s.profile === profile);
  for (const [comboIndex, combo] of combos.entries()) {
    const runs = [];
    let run = 1;
    const pick = (profile, count, start) => {
      const pool = byProfile(profile);
      return Array.from({length: count}, (_, k) => pool[(start + k * 3 + comboIndex) % pool.length]);
    };
    for (const sample of pick('long-paragraph', 5, 0)) runs.push({run: run++, scenario: 'long-paragraph', sampleId: sample.id});
    for (const sample of pick('reflow', 5, 1)) runs.push({run: run++, scenario: 'reflow', sampleId: sample.id});
    for (const sample of pick('repeated-sentence', 5, 2)) runs.push({run: run++, scenario: 'repeated-sentence', sampleId: sample.id});
    const stalePool = byProfile('long-paragraph').filter(sample => sample.layer === 'original');
    const newerPool = byProfile('reflow').filter(sample => sample.layer === 'original');
    for (let k = 0; k < 5; k++) {
      const stale = stalePool[(k + comboIndex) % stalePool.length];
      const newer = newerPool[(k * 2 + comboIndex + 1) % newerPool.length];
      runs.push({run: run++, scenario: 'offline-conflict', sampleId: stale.id, newerSampleId: newer.id, expectedOutcome: 'keep-newer', recoveryPath: 'stale-write-409+retain-incoming'});
    }
    directed[combo] = runs;
  }
  return {version: 1, book: {bookId, contentVersion, chapterId: 'ch01', passages}, sameEdition, changed, directed};
}

export function sampleById(corpus, id) {
  return corpus.sameEdition.find(s => s.id === id) || null;
}

export function corpusPassage(corpus, passageId) {
  return corpus.book.passages.find(p => p.id === passageId) || null;
}

export function webLocatorForSample(corpus, sample, payloadOverrides = {}) {
  const passage = corpusPassage(corpus, sample.passageId);
  const text = layerTextFor(passage, sample.layer, sample.targetLanguage || 'zh');
  const offset = sample.expectedOffset;
  const context = readingContextForOffset(text, offset);
  const mode = sample.layer === 'original' ? 'en' : 'zh';
  const variant = sample.layer === 'original' ? 'literal' : sample.layer;
  const payload = locatorPayload({
    chapterId: passage.chapterId, passageId: passage.id, contentVersion: corpus.book.contentVersion,
    layer: sample.layer, targetLanguage: sample.targetLanguage, layerOffset: offset,
    layerFingerprint: sha256Hex(text), context, mode, variant, offset: 0, withinParagraph: 0,
    ...payloadOverrides
  });
  if (sample.layer === 'original') {
    let scalar = 0, utf16 = 0;
    for (const character of text) {
      if (utf16 === offset) break;
      utf16 += character.length; scalar++;
    }
    if (utf16 === offset) payload.sourceCharacterOffset = scalar;
  }
  return payload;
}

export function corpusToWebBook(corpus, {bookId = corpus.book.bookId, contentVersion = corpus.book.contentVersion} = {}) {
  const paragraphs = corpus.book.passages.map(p => ({
    id: p.id,
    original: p.original,
    translations: {
      literal: {text: p.literal, targetLanguage: 'zh', original: p.original, status: 'ready'},
      interpretive: {text: p.interpretive, targetLanguage: 'zh', original: p.original, status: 'ready'}
    }
  }));
  return {
    bookId, contentVersion,
    title: {zh: '定位交接验收', en: 'Locator Handoff Acceptance'},
    author: 'Synthetic Fixture',
    source: {format: 'txt', sha256: contentVersion, kind: 'book'},
    sourceLanguage: 'en',
    chapters: [{id: 'ch01', number: 1, kind: 'body', title: {zh: '第一章', en: 'Chapter One'}}],
    sections: [{number: 1, chapterId: 'ch01', paragraphs}],
    annotations: [], glossary: [],
    readingStart: {chapterId: 'ch01', passageId: 'p001'}
  };
}

export function webOriginFixture(corpus) {
  const fixture = {};
  for (const combo of ['web->ios', 'web->mac']) {
    fixture[combo] = corpus.directed[combo].filter(run => run.scenario !== 'offline-conflict').map(run => {
      const sample = sampleById(corpus, run.sampleId);
      return {
        run: run.run, scenario: run.scenario, sampleId: sample.id,
        expectedText: sample.quote, expectedOffset: sample.expectedOffset,
        layer: sample.layer, targetLanguage: sample.targetLanguage,
        syncVersion: corpus.book.contentVersion,
        payload: webLocatorForSample(corpus, sample)
      };
    });
  }
  return fixture;
}
