import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {buildLocatorCorpus, layerTextFor, corpusPassage, webLocatorForSample, webOriginFixture, corpusToWebBook} from './locator-handoff-corpus.mjs';
import {inspectReadingPositionFor, resolveReadingPosition} from '../app/reading-progress.mjs';
import {findContextCandidates, normalizeLocatorInput, passageLayerText, readingContextForOffset, sha256Hex} from '../app/reading-locator.mjs';

const fixturePath = name => new URL('./fixtures/locator-handoff/' + name, import.meta.url);
let cachedCorpus;
const corpus = async () => cachedCorpus ??= buildLocatorCorpus();

test('committed locator handoff fixtures match the deterministic corpus and current Web payloads', async () => {
  const current = await corpus();
  const committed = JSON.parse(await readFile(fixturePath('corpus.json'), 'utf8'));
  assert.deepEqual(committed, JSON.parse(JSON.stringify(current)));
  const origin = JSON.parse(await readFile(fixturePath('web-origin.json'), 'utf8'));
  assert.deepEqual(origin, JSON.parse(JSON.stringify(webOriginFixture(current))));
});

test('Web resolves all 90 same-edition locator samples to the target sentence', async () => {
  const data = await corpus();
  const book = corpusToWebBook(data);
  let hits = 0;
  for (const sample of data.sameEdition) {
    const payload = webLocatorForSample(data, sample);
    const inspection = inspectReadingPositionFor(book, payload);
    assert.equal(inspection.issue, null, sample.id + ' should be valid');
    const resolved = resolveReadingPosition(book, payload);
    assert.ok(resolved, sample.id);
    assert.equal(resolved.layerOffset, sample.expectedOffset, sample.id);
    assert.equal(resolved.layerFingerprint, sample.expectedFingerprint, sample.id);
    const passage = corpusPassage(data, sample.passageId);
    const text = layerTextFor(passage, sample.layer, sample.targetLanguage || 'zh');
    assert.equal(text.slice(resolved.layerOffset, resolved.layerOffset + sample.quote.length), sample.quote, sample.id);
    assert.deepEqual(readingContextForOffset(text, resolved.layerOffset), sample.expectedContext, sample.id);
    assert.equal(findContextCandidates(text, sample.expectedContext).length, 1, sample.id + ' context must be unique');
    const passageWeb = book.sections[0].paragraphs.find(p => p.id === sample.passageId);
    const normalized = normalizeLocatorInput(payload, passageWeb);
    assert.equal(normalized.layerOffset, sample.expectedOffset, sample.id);
    assert.equal(normalized.layerFingerprint, sha256Hex(passageLayerText(passageWeb, sample.layer, sample.targetLanguage || 'zh')));
    if (sample.layer !== 'original') assert.equal(normalized.sourceCharacterOffset, undefined, sample.id + ' must not fabricate a source offset');
    hits++;
  }
  assert.equal(hits, 90);
});

test('Web reports all 30 changed-edition and ambiguity samples and exposes a recoverable fallback', async () => {
  const data = await corpus();
  const book = corpusToWebBook(data);
  let prompts = 0, fallbacks = 0;
  for (const entry of data.changed) {
    const inspection = inspectReadingPositionFor(book, entry.payload);
    assert.equal(inspection.issue, entry.expectedIssue, entry.id);
    assert.equal(inspection.position, null, entry.id + ' must not silently adopt a stale position');
    const passage = corpusPassage(data, entry.passageId);
    const text = layerTextFor(passage, entry.layer, entry.targetLanguage || 'zh');
    if (entry.expectedFallback === 'candidate') {
      assert.deepEqual(inspection.candidates, [entry.expectedFallbackOffset], entry.id);
      const target = text.slice(entry.expectedFallbackOffset, entry.expectedFallbackOffset + entry.quote.length);
      assert.equal(target, entry.quote, entry.id);
      const rebuilt = {
        ...entry.payload,
        layerOffset: entry.expectedFallbackOffset,
        layerFingerprint: sha256Hex(text),
        context: readingContextForOffset(text, entry.expectedFallbackOffset),
        offset: 0, withinParagraph: 0
      };
      assert.equal(inspectReadingPositionFor(book, {...rebuilt, revision: 1}).issue, null, entry.id + ' candidate rebuilds a valid locator');
      fallbacks++;
    } else {
      if (entry.expectedIssue === 'ambiguous_context') {
        assert.deepEqual([...inspection.candidates].sort((a, b) => a - b), entry.expectedCandidates, entry.id);
        assert.ok(inspection.candidates.length >= 2);
      } else {
        assert.ok(inspection.candidates.length <= 1);
      }
      const fallback = {
        passageId: entry.passageId, chapterId: entry.passageId ? 'ch01' : null, contentVersion: data.book.contentVersion,
        mode: entry.payload.mode, variant: entry.payload.variant, offset: 0
      };
      assert.equal(inspectReadingPositionFor(book, fallback).issue, null, entry.id + ' paragraph fallback is readable');
      fallbacks++;
    }
    prompts++;
  }
  assert.equal(prompts, 30);
  assert.equal(fallbacks, 30);
});

test('Web attaches a verified locator text point to its DOM layer and rejects tampered fingerprints, context, target language or text', async () => {
  const {attachReadingLocator} = await import('../app/reader-page-inputs.mjs');
  const data = await corpus();
  const book = corpusToWebBook(data);
  const sample = data.sameEdition.find(row => row.layer === 'literal');
  const row = corpusPassage(data, sample.passageId);
  const webPassage = book.sections[0].paragraphs.find(item => item.id === sample.passageId);
  const text = layerTextFor(row, 'literal', 'zh');
  const layerNode = (kind, content, dataset = {}) => ({lang: kind === 'original' ? 'en' : 'zh-Hans',
    dataset: {readingLayer: kind, ...dataset}, textContent: content, closest: () => null,
    getBoundingClientRect: () => ({height: 100, width: 400, top: 0, bottom: 100})});
  const dom = translation => {
    const nodes = [layerNode('original', row.original), layerNode('translation', translation, {variant: 'literal', translationTarget: 'zh'})];
    const passage = {querySelectorAll: () => nodes};
    return {querySelector: selector => selector.includes('data-id') ? passage : null};
  };
  const payload = webLocatorForSample(data, sample);
  const attached = attachReadingLocator(dom(text), payload, webPassage);
  assert.equal(attached.readingLayer.kind, 'translation');
  assert.equal(attached.readingLayer.variant, 'literal');
  assert.equal(attached.readingLayer.textPoint.offset, sample.expectedOffset);
  assert.equal(attached.readingLayer.textPoint.sample, text.slice(sample.expectedOffset - 12, sample.expectedOffset + 12));

  const badFingerprint = {...payload, layerFingerprint: '0'.repeat(64)};
  assert.deepEqual(attachReadingLocator(dom(text), badFingerprint, webPassage), badFingerprint);
  const badContext = {...payload, layerOffset: payload.layerOffset + 5};
  assert.equal(attachReadingLocator(dom(text), badContext, webPassage).readingLayer, undefined);
  const badTarget = {...payload, targetLanguage: 'ja'};
  assert.deepEqual(attachReadingLocator(dom(text), badTarget, webPassage), badTarget);
  const altered = attachReadingLocator(dom(text.replace('记录员', '改员')), payload, webPassage);
  assert.equal(altered.readingLayer, undefined);

  const originalSample = data.sameEdition.find(item => item.layer === 'original');
  const originalRow = corpusPassage(data, originalSample.passageId);
  const originalWebPassage = book.sections[0].paragraphs.find(item => item.id === originalSample.passageId);
  const originalNodes = [layerNode('original', originalRow.original)];
  const originalText = {querySelector: selector => selector.includes('data-id') ? {querySelectorAll: () => originalNodes} : null};
  const attachedOriginal = attachReadingLocator(originalText, webLocatorForSample(data, originalSample), originalWebPassage);
  assert.equal(attachedOriginal.readingLayer.kind, 'original');
  assert.equal(attachedOriginal.readingLayer.textPoint.offset, originalSample.expectedOffset);
});

test('Web source locators survive long paragraphs, reflow context and repeated sentences uniquely', async () => {
  const data = await corpus();
  const picked = ['long-paragraph', 'reflow', 'repeated-sentence'].map(profile => data.sameEdition.find(s => s.profile === profile));
  for (const sample of picked) {
    const payload = webLocatorForSample(data, sample);
    assert.equal(payload.locatorVersion, 2);
    assert.equal(payload.layer, sample.layer);
    assert.equal(payload.layerOffset, sample.expectedOffset);
    assert.equal(payload.context.before.length <= 24, true);
    assert.equal(payload.context.after.length <= 40, true);
    if (sample.layer !== 'original') assert.equal(payload.sourceCharacterOffset, undefined);
  }
});
