import {isTranslationTarget} from './translation-target.mjs';
import {validParagraphAnchor} from './paragraph-anchor.mjs';

// Version 2 locators carry an exact UTF-16 offset in the displayed text layer
// together with a layer fingerprint and bounded surrounding context. Legacy
// positions without locatorVersion retain their previous source-only shape.
export const READING_LOCATOR_VERSION = 2;
export const LOCATOR_LAYERS = Object.freeze(['original', 'literal', 'interpretive']);
export const LOCATOR_BEFORE_LIMIT = 24;
export const LOCATOR_AFTER_LIMIT = 40;
const HEX64 = /^[a-f0-9]{64}$/;
const K = new Uint32Array([
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
]);

function utf8Bytes(value) {
  if (typeof TextEncoder === 'function') return new TextEncoder().encode(String(value));
  const text = String(value), out = [];
  for (const character of text) {
    let code = character.codePointAt(0);
    if (code <= 0x7f) out.push(code);
    else if (code <= 0x7ff) out.push(0xc0 | (code >> 6), 0x80 | (code & 0x3f));
    else if (code <= 0xffff) out.push(0xe0 | (code >> 12), 0x80 | ((code >> 6) & 0x3f), 0x80 | (code & 0x3f));
    else out.push(0xf0 | (code >> 18), 0x80 | ((code >> 12) & 0x3f), 0x80 | ((code >> 6) & 0x3f), 0x80 | (code & 0x3f));
  }
  return new Uint8Array(out);
}

export function sha256Hex(value) {
  const bytes = utf8Bytes(value);
  const bitLength = bytes.length * 8;
  const paddedLength = Math.ceil((bytes.length + 9) / 64) * 64;
  const data = new Uint8Array(paddedLength);
  data.set(bytes);
  data[bytes.length] = 0x80;
  let remaining = bitLength;
  for (let index = paddedLength - 1; index >= paddedLength - 8; index--) {
    data[index] = remaining & 0xff;
    remaining = Math.floor(remaining / 256);
  }
  const hash = new Uint32Array([
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
  ]);
  const w = new Uint32Array(64);
  for (let offset = 0; offset < paddedLength; offset += 64) {
    for (let i = 0; i < 16; i++) {
      const at = offset + i * 4;
      w[i] = (data[at] << 24) | (data[at + 1] << 16) | (data[at + 2] << 8) | data[at + 3];
    }
    for (let i = 16; i < 64; i++) {
      const s0 = ((w[i - 15] >>> 7) | (w[i - 15] << 25)) ^ ((w[i - 15] >>> 18) | (w[i - 15] << 14)) ^ (w[i - 15] >>> 3);
      const s1 = ((w[i - 2] >>> 17) | (w[i - 2] << 15)) ^ ((w[i - 2] >>> 19) | (w[i - 2] << 13)) ^ (w[i - 2] >>> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) >>> 0;
    }
    let [a, b, c, d, e, f, g, h] = hash;
    for (let i = 0; i < 64; i++) {
      const S1 = ((e >>> 6) | (e << 26)) ^ ((e >>> 11) | (e << 21)) ^ ((e >>> 25) | (e << 7));
      const ch = (e & f) ^ (~e & g);
      const temp1 = (h + S1 + ch + K[i] + w[i]) >>> 0;
      const S0 = ((a >>> 2) | (a << 30)) ^ ((a >>> 13) | (a << 19)) ^ ((a >>> 22) | (a << 10));
      const maj = (a & b) ^ (a & c) ^ (b & c);
      const temp2 = (S0 + maj) >>> 0;
      h = g; g = f; f = e; e = (d + temp1) >>> 0;
      d = c; c = b; b = a; a = (temp1 + temp2) >>> 0;
    }
    hash[0] = (hash[0] + a) >>> 0; hash[1] = (hash[1] + b) >>> 0;
    hash[2] = (hash[2] + c) >>> 0; hash[3] = (hash[3] + d) >>> 0;
    hash[4] = (hash[4] + e) >>> 0; hash[5] = (hash[5] + f) >>> 0;
    hash[6] = (hash[6] + g) >>> 0; hash[7] = (hash[7] + h) >>> 0;
  }
  return Array.from(hash, value => value.toString(16).padStart(8, '0')).join('');
}

export function normalizeLocatorLayer(value, fallbackMode, fallbackVariant) {
  if (LOCATOR_LAYERS.includes(value)) return value;
  if (value !== undefined && value !== null && value !== '') return null;
  if (fallbackMode === 'en') return 'original';
  return ['literal', 'interpretive'].includes(fallbackVariant) ? fallbackVariant : 'interpretive';
}

export function isReadingLocator(position) {
  return position?.locatorVersion === READING_LOCATOR_VERSION ||
    position?.layer !== undefined || position?.layerOffset !== undefined ||
    position?.layerFingerprint !== undefined || position?.context !== undefined;
}

export function passageLayerText(passage, layer, targetLanguage = 'zh') {
  if (!passage) return null;
  if (layer === 'original') {
    if (typeof passage.original === 'string') return passage.original;
    if (typeof passage.text === 'string') return passage.text;
    return null;
  }
  if (!['literal', 'interpretive'].includes(layer)) return null;
  const language = targetLanguage || 'zh';
  const translated = language === 'zh'
    ? passage.translations
    : (passage.translationsByLanguage?.[language] ??
       (passage.translations?.literal?.targetLanguage === language || passage.translations?.interpretive?.targetLanguage === language ? passage.translations : null));
  const row = translated?.[layer];
  if (!row || typeof row.text !== 'string' || !row.text.trim()) return null;
  if (typeof row.original === 'string') {
    const original = typeof passage.original === 'string' ? passage.original : passage.text;
    if (typeof original !== 'string' || row.original !== original) return null;
  }
  if (typeof row.targetLanguage === 'string' && row.targetLanguage !== language) return null;
  return row.text;
}

export function locatorTargetLanguage(position) {
  if (!position || position.layer === 'original' || position.layer === undefined) return null;
  return typeof position.targetLanguage === 'string' && position.targetLanguage ? position.targetLanguage : 'zh';
}

export function readingContextForOffset(text, offset) {
  const value = typeof text === 'string' ? text : '';
  const at = Number.isSafeInteger(offset) ? Math.max(0, Math.min(value.length, offset)) : 0;
  return {
    before: value.slice(Math.max(0, at - LOCATOR_BEFORE_LIMIT), at),
    after: value.slice(at, Math.min(value.length, at + LOCATOR_AFTER_LIMIT))
  };
}

export function validReadingContext(context) {
  return !!context && typeof context === 'object' && !Array.isArray(context) &&
    typeof context.before === 'string' && typeof context.after === 'string' &&
    context.before.length <= LOCATOR_BEFORE_LIMIT && context.after.length <= LOCATOR_AFTER_LIMIT &&
    (context.before.length > 0 || context.after.length > 0) &&
    Object.keys(context).every(key => ['before', 'after'].includes(key));
}

export function readingContextMatches(text, offset, context) {
  if (!validReadingContext(context) || typeof text !== 'string' || !Number.isSafeInteger(offset) || offset < 0 || offset > text.length) return false;
  const actual = readingContextForOffset(text, offset);
  return actual.before === context.before && actual.after === context.after;
}

export function scalarOffsetForUTF16(text, utf16Offset) {
  if (typeof text !== 'string' || !Number.isSafeInteger(utf16Offset) || utf16Offset < 0 || utf16Offset > text.length) return undefined;
  let scalar = 0;
  let consumed = 0;
  for (const character of text) {
    if (consumed === utf16Offset) return scalar;
    if (consumed > utf16Offset) return undefined;
    consumed += character.length;
    scalar++;
  }
  return consumed === utf16Offset ? scalar : undefined;
}

export function utf16OffsetForScalar(text, scalarOffset) {
  if (typeof text !== 'string' || !Number.isSafeInteger(scalarOffset) || scalarOffset < 0) return undefined;
  let scalar = 0;
  let utf16 = 0;
  for (const character of text) {
    if (scalar === scalarOffset) return utf16;
    utf16 += character.length;
    scalar++;
  }
  return scalar === scalarOffset ? utf16 : undefined;
}

export function findContextCandidates(text, context) {
  if (typeof text !== 'string' || !validReadingContext(context) || (!context.before && !context.after)) return [];
  const needle = context.before + context.after;
  if (!needle) return [];
  const candidates = [];
  let from = 0;
  while (from <= text.length - needle.length) {
    const at = text.indexOf(needle, from);
    if (at < 0) break;
    const offset = at + context.before.length;
    if (text.slice(Math.max(0, offset - context.before.length), offset) === context.before &&
        text.slice(offset, offset + context.after.length) === context.after) candidates.push(offset);
    from = at + 1;
  }
  return [...new Set(candidates)];
}

export function inspectLocatorText(text, position) {
  if (!isReadingLocator(position)) return null;
  if (position.locatorVersion !== READING_LOCATOR_VERSION) return 'invalid';
  if (!LOCATOR_LAYERS.includes(position.layer)) return 'invalid';
  if (!Number.isSafeInteger(position.layerOffset) || position.layerOffset < 0) return 'invalid';
  if (typeof position.layerFingerprint !== 'string' || !HEX64.test(position.layerFingerprint)) return 'invalid';
  if (!validReadingContext(position.context)) return 'invalid';
  if (position.layer === 'original') {
    if (position.targetLanguage !== undefined && position.targetLanguage !== null) return 'invalid';
  } else if (!isTranslationTarget(position.targetLanguage)) return 'invalid';
  if (typeof text !== 'string') return position.layer === 'original' ? 'original_missing' : 'translation_missing';
  if (sha256Hex(text) !== position.layerFingerprint) return position.layer === 'original' ? 'text_changed' : 'translation_changed';
  if (position.layerOffset > text.length) return 'position_out_of_range';
  if (!readingContextMatches(text, position.layerOffset, position.context)) {
    const candidates = findContextCandidates(text, position.context);
    return candidates.length === 0 ? 'context_mismatch' : candidates.length === 1 ? 'context_mismatch' : 'ambiguous_context';
  }
  return null;
}

export function locatorIssue(position, passage) {
  if (!isReadingLocator(position)) return null;
  const target = locatorTargetLanguage(position);
  const text = passage ? passageLayerText(passage, position.layer, target || 'zh') : null;
  return inspectLocatorText(text, position);
}

export function normalizeLocatorInput(input, passage) {
  if (!isReadingLocator(input)) return null;
  if (input.locatorVersion !== READING_LOCATOR_VERSION) throw Object.assign(Error('阅读位置版本不正确'), {status: 400, code: 'INVALID_LOCATOR'});
  if (!LOCATOR_LAYERS.includes(input.layer)) throw Object.assign(Error('阅读位置的文本层不正确'), {status: 400, code: 'INVALID_LOCATOR'});
  if (!Number.isSafeInteger(input.layerOffset) || input.layerOffset < 0) throw Object.assign(Error('阅读位置的文本偏移不正确'), {status: 400, code: 'INVALID_LOCATOR'});
  if (typeof input.layerFingerprint !== 'string' || !HEX64.test(input.layerFingerprint)) throw Object.assign(Error('阅读位置的文本指纹不正确'), {status: 400, code: 'INVALID_LOCATOR'});
  if (!validReadingContext(input.context)) throw Object.assign(Error('阅读位置的上下文不正确'), {status: 400, code: 'INVALID_LOCATOR'});
  const target = input.layer === 'original' ? null : input.targetLanguage;
  if (input.layer === 'original') {
    if (input.targetLanguage !== undefined && input.targetLanguage !== null) throw Object.assign(Error('原文位置不能带译入语言'), {status: 400, code: 'INVALID_LOCATOR'});
  } else if (!isTranslationTarget(target)) throw Object.assign(Error('译入语言不正确'), {status: 400, code: 'INVALID_LOCATOR'});
  if (input.mode === 'en' && input.layer !== 'original' || input.mode === 'zh' && input.layer === 'original') throw Object.assign(Error('阅读位置与视图层不一致'), {status: 400, code: 'INVALID_LOCATOR'});
  if (input.layer !== 'original' && input.variant !== input.layer) throw Object.assign(Error('阅读位置与译文类型不一致'), {status: 400, code: 'INVALID_LOCATOR'});
  if (input.layer !== 'original' && input.sourceCharacterOffset !== undefined) throw Object.assign(Error('译文位置不能填写原文偏移'), {status: 400, code: 'INVALID_LOCATOR'});
  const text = passageLayerText(passage, input.layer, target || 'zh');
  if (text === null) throw Object.assign(Error(input.layer === 'original' ? '阅读位置的原文已变化' : '阅读位置的译本已变化或尚未就绪'), {status: 409, code: 'POSITION_TEXT_CHANGED'});
  if (input.layerOffset > text.length) throw Object.assign(Error('阅读位置的文本偏移超出这段文字'), {status: 400, code: 'INVALID_LOCATOR'});
  if (sha256Hex(text) !== input.layerFingerprint) throw Object.assign(Error(input.layer === 'original' ? '阅读位置的原文已变化，请重新核对' : '阅读位置的译本已变化，请重新核对'), {status: 409, code: 'POSITION_TEXT_CHANGED'});
  if (!readingContextMatches(text, input.layerOffset, input.context)) throw Object.assign(Error('阅读位置前后的文字已变化，请重新核对'), {status: 409, code: 'POSITION_CONTEXT_CHANGED'});
  const normalized = {
    locatorVersion: READING_LOCATOR_VERSION,
    layer: input.layer,
    ...(target ? {targetLanguage: target} : {}),
    layerOffset: input.layerOffset,
    layerFingerprint: input.layerFingerprint,
    context: {before: input.context.before, after: input.context.after}
  };
  if (input.layer === 'original') {
    const scalar = scalarOffsetForUTF16(text, input.layerOffset);
    if (scalar !== undefined && input.sourceCharacterOffset === undefined) normalized.sourceCharacterOffset = scalar;
  }
  return normalized;
}

export function inspectReadingPosition(book, position) {
  if (!position || typeof position !== 'object' || !book) return {position: null, issue: 'invalid', candidates: []};
  if (!validParagraphAnchor(position) || !['zh', 'en', 'parallel'].includes(position.mode) || !['literal', 'interpretive'].includes(position.variant)) {
    return {position: null, issue: 'invalid', candidates: []};
  }
  const section = Array.isArray(book.sections) ? book.sections.find(row => row.paragraphs?.some(passage => passage.id === position.passageId)) : null;
  const passage = section?.paragraphs.find(row => row.id === position.passageId);
  if (!section || !passage) return {position: null, issue: 'paragraph_removed', candidates: []};
  if (position.contentVersion && position.contentVersion !== book.contentVersion) {
    return {position: null, issue: 'version_changed', candidates: [], passage};
  }
  if (isReadingLocator(position)) {
    const issue = locatorIssue(position, passage);
    if (issue) {
      const target = locatorTargetLanguage(position);
      const text = passageLayerText(passage, position.layer, target || 'zh');
      const candidates = typeof text === 'string' ? findContextCandidates(text, position.context) : [];
      return {position: null, issue, candidates, passage};
    }
  }
  return {position: {...position, chapterId: section.chapterId}, issue: null, candidates: [], passage};
}
