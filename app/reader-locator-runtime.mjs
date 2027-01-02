import {locatorTargetLanguage,passageLayerText,readingContextForOffset,sha256Hex,scalarOffsetForUTF16} from './reading-locator.mjs';
import {sentenceSlices} from './live-speech.mjs';
import {inspectReadingPositionFor} from './reading-progress.mjs';

// Shared reader locator runtime: keeps the fixed startup bundle within budget
// while preserving exact Locator v2 drawing, recovery and listening handoff.
export function createReaderLocatorRuntime($,label,READER_UI,announceUi,getBook,getState,getParagraphs,getActiveTarget,resetOverrides,setUnresolved,progressAutosave,progressSync,progressActivity,positionRecovery,refreshPositionRecovery,cachePosition,persist,renderChapter,restoreAnchor,setTranslationTarget,openingPreferences,chineseOnly,resumeSummary,captureLayer,api,readerOwner,getRecordsUnavailable,clearLookup,clearSelected) {
  let locatorRecovery = null, pendingLayerSwitch = null;
  let listeningRevision = 0, listeningQueue = Promise.resolve(), pendingListening = null;

  function locatorForVisible(position, visible) {
    const layer = visible?.readingLayer;
    if (!layer || visible.passageId !== position.passageId) return null;
    const passage = getParagraphs().get(position.passageId), point = layer.textPoint;
    if (!passage || !Number.isSafeInteger(point?.offset) || point.offset < 0) return null;
    const kind = layer.kind === 'original' ? 'original' : layer.variant;
    const target = layer.kind === 'translation' ? (layer.targetLanguage || locatorTargetLanguage(position) || 'zh') : null;
    const canonical = passageLayerText(passage, kind, target || 'zh');
    if (canonical === null || point.offset > canonical.length) return null;
    const sample = canonical.slice(Math.max(0, point.offset - 12), point.offset + 12);
    if (point.sample !== undefined && point.sample !== sample) return null;
    const context = readingContextForOffset(canonical, point.offset);
    if (!context.before && !context.after) return null;
    const mode = kind === 'original' ? (position.mode === 'zh' ? 'en' : position.mode) : (position.mode === 'en' ? 'zh' : position.mode);
    const variant = kind === 'original' ? position.variant : kind;
    const next = {...position, mode, variant, locatorVersion: 2, layer: kind, ...(target ? {targetLanguage: target} : {}),
      layerOffset: point.offset, layerFingerprint: sha256Hex(canonical), context,
      readingLayer: {...layer, ...(target ? {targetLanguage: target} : {})}};
    if (kind === 'original') {
      const sourceCharacterOffset = scalarOffsetForUTF16(canonical, point.offset);
      if (sourceCharacterOffset !== undefined) next.sourceCharacterOffset = sourceCharacterOffset;
    } else delete next.sourceCharacterOffset;
    return next;
  }

  function visibleLocator(position) {
    const state = getState();
    const visible = captureLayer(position, state.mode);
    return visible?.passageId === position.passageId ? locatorForVisible(position, visible) : null;
  }

  function snapshotLayer(base) {
    if (!base) return null;
    const state = getState(), passage = getParagraphs().get(base.passageId);
    if (!passage) return null;
    const visible = captureLayer(base, state.mode);
    const layer = visible?.readingLayer, point = layer?.textPoint;
    if (!layer || !Number.isSafeInteger(point?.offset)) return null;
    const kind = layer.kind === 'original' ? 'original' : layer.variant;
    const target = layer.kind === 'translation' ? (layer.targetLanguage || getActiveTarget() || 'zh') : null;
    const text = passageLayerText(passage, kind, target || 'zh');
    if (text === null || point.offset < 0 || point.offset > text.length) return null;
    return {base, kind, target, text, offset: point.offset};
  }

  function sentenceIndexAt(text, offset, language) {
    const slices = sentenceSlices(text, language);
    const index = slices.findIndex(slice => offset >= slice.start && offset < slice.end);
    return index >= 0 ? {index, slices} : null;
  }

  function mappedLayerAnchor(snapshot, kind, target) {
    if (!snapshot) return null;
    const state = getState(), passage = getParagraphs().get(snapshot.base.passageId);
    if (!passage) return null;
    const nextText = passageLayerText(passage, kind, target || 'zh');
    if (nextText === null) return null;
    const book = getBook();
    const located = sentenceIndexAt(snapshot.text, snapshot.offset, snapshot.kind === 'original' ? (book?.sourceLanguage || 'und') : (snapshot.target || 'zh'));
    if (!located) return null;
    const nextSlices = sentenceSlices(nextText, target || 'zh');
    const targetSlice = nextSlices[located.index];
    if (!targetSlice) return null;
    const context = readingContextForOffset(nextText, targetSlice.start);
    const next = {...snapshot.base, mode: kind === 'original' ? state.mode === 'zh' ? 'en' : state.mode : state.mode === 'en' ? 'zh' : state.mode,
      variant: kind === 'original' ? state.variant : kind, locatorVersion: 2, layer: kind,
      ...(kind === 'original' ? {} : {targetLanguage: target || 'zh'}), layerOffset: targetSlice.start,
      layerFingerprint: sha256Hex(nextText), context};
    delete next.readingLayer;
    if (kind === 'original') {
      const sourceCharacterOffset = scalarOffsetForUTF16(nextText, targetSlice.start);
      if (sourceCharacterOffset !== undefined) next.sourceCharacterOffset = sourceCharacterOffset;
    } else delete next.sourceCharacterOffset;
    return next;
  }

  function planViewSwitch(snapshot, mode, variant, target) {
    if (!snapshot) return;
    const nextKind = mode === 'en' ? 'original' : mode === 'zh' ? variant : (snapshot.kind === 'translation' ? variant : 'original');
    if (nextKind !== snapshot.kind || (nextKind !== 'original' && target !== (snapshot.target || 'zh'))) {
      pendingLayerSwitch = {snapshot, next: {kind: nextKind, target: nextKind === 'original' ? null : target}};
    }
  }
  function planVariantSwitch(snapshot, variant, target) {
    if (snapshot && snapshot.kind !== 'original' && snapshot.kind !== variant) {
      pendingLayerSwitch = {snapshot, next: {kind: variant, target}};
    }
  }
  function planTargetSwitch(base, target) {
    if (pendingLayerSwitch) return;
    const snapshot = base ? snapshotLayer(base) : null;
    if (snapshot && snapshot.kind !== 'original') pendingLayerSwitch = {snapshot, next: {kind: snapshot.kind, target}};
  }
  function takeMappedAnchor(currentAnchor) {
    const switching = pendingLayerSwitch;
    pendingLayerSwitch = null;
    if (!switching) return currentAnchor;
    return mappedLayerAnchor(switching.snapshot, switching.next.kind, switching.next.target) || currentAnchor;
  }

  function fallbackPosition(raw, inspection) {
    const book = getBook(), paragraphMap = getParagraphs(), state = getState();
    const indexed = raw?.passageId ? paragraphMap.get(raw.passageId) : null, passage = inspection?.passage || indexed;
    if (!raw || !passage) return null;
    const chapterId = passage.chapterId || indexed?.chapterId || raw.chapterId || state.chapterId;
    const target = locatorTargetLanguage(raw) || 'zh';
    const text = raw.layer ? passageLayerText(passage, raw.layer, raw.layer === 'original' ? '' : target) : null;
    if (inspection?.candidates?.length === 1 && text !== null && Number.isSafeInteger(raw.layerOffset)) {
      const offset = inspection.candidates[0];
      return {passageId: raw.passageId, chapterId, contentVersion: book.contentVersion, mode: raw.mode, variant: raw.variant,
        offset: Number.isFinite(raw.offset) ? raw.offset : 100, locatorVersion: 2, layer: raw.layer,
        ...(raw.layer !== 'original' ? {targetLanguage: target} : {}), layerOffset: offset,
        layerFingerprint: sha256Hex(text), context: readingContextForOffset(text, offset)};
    }
    return {passageId: raw.passageId, chapterId, contentVersion: book.contentVersion, mode: raw.mode, variant: raw.variant,
      offset: Number.isFinite(raw.offset) ? raw.offset : 100};
  }
  function showRecovery(raw, inspection) {
    if (!raw || !inspection?.issue) return false;
    const anchor = fallbackPosition(raw, inspection);
    locatorRecovery = {raw, inspection, anchor};
    setUnresolved(true); progressAutosave.cancel();
    const notice = $('progress-notice');
    label(notice.querySelector('p'), READER_UI + 'progressConflict'); notice.hidden = false;
    announceUi(READER_UI + 'progressConflict');
    return true;
  }
  function showRemoteRecovery(raw) {
    const inspection = inspectReadingPositionFor(getBook(), raw);
    if (inspection.issue && inspection.issue !== 'invalid') showRecovery(raw, inspection);
  }
  function fallbackForRemote(raw) {
    const inspection = inspectReadingPositionFor(getBook(), raw);
    if (inspection.issue && inspection.issue !== 'invalid' && inspection.issue !== 'paragraph_removed') return fallbackPosition(raw, inspection);
    return null;
  }
  function resolveRemote(fresh, {explicitEntry, alreadySaved, pendingPosition, recordsPositionUnresolved}) {
    const book = getBook();
    const inspection = inspectReadingPositionFor(book, fresh.position);
    const pendingPending = pendingPosition?.pending === true;
    const listening = (!fresh.offline && !pendingPending) ? listeningHandoff(fresh) : null;
    if (!listening && !inspection.position && fresh.position && !fresh.offline && !explicitEntry && !recordsPositionUnresolved && !pendingPending && !alreadySaved
        && inspection.issue && inspection.issue !== 'invalid') {
      showRecovery(fresh.position, inspection);
    }
    return {inspection, listening};
  }
  function handleRecovery(useRemote, event) {
    const recovery = locatorRecovery;
    locatorRecovery = null;
    if (!recovery) return false;
    const book = getBook(), state = getState();
    positionRecovery.retain({bookId: book.bookId, local: recovery.raw, remote: null});
    refreshPositionRecovery();
    progressAutosave.cancel(); progressSync.adopt(recovery.raw?.revision || 0); setUnresolved(false);
    if (useRemote && recovery.anchor) {
      const target = recovery.anchor;
      if (target.layer && target.layer !== 'original' && target.targetLanguage) setTranslationTarget(target.targetLanguage);
      Object.assign(state, {chapterId: target.chapterId}, openingPreferences(target, {sourceOnly: chineseOnly(book)}));
      resetOverrides(); clearLookup(); clearSelected(); renderChapter(); restoreAnchor(target);
      cachePosition({...target, contentVersion: book.contentVersion, chapterLabel: resumeSummary(book, target)?.label, pending: false});
      announceUi(READER_UI + 'positionReturned');
    } else {
      if (!useRemote) progressActivity.interact(event);
      persist();
      announceUi(READER_UI + 'positionKept');
    }
    $('progress-notice').hidden = true;
    event?.preventDefault?.();
    return true;
  }

  function syncListeningRevision(records) { if (Number.isInteger(records?.listeningPosition?.revision)) listeningRevision = records.listeningPosition.revision; }
  function adoptListeningRevision(records) { listeningRevision = records?.listeningPosition?.revision || 0; }
  function saveListeningPosition(detail) {
    const book = getBook(), state = getState();
    if (!book || !detail?.passageId || !readerOwner() || getRecordsUnavailable() || !Number.isSafeInteger(detail.layerOffset)) return Promise.resolve(null);
    const passage = getParagraphs().get(detail.passageId); if (!passage) return Promise.resolve(null);
    const layer = detail.layer || 'original';
    if (!['original', 'literal', 'interpretive'].includes(layer)) return Promise.resolve(null);
    const target = layer === 'original' ? null : (detail.targetLanguage || getActiveTarget() || 'zh');
    const canonical = passageLayerText(passage, layer, target || 'zh'); if (canonical === null) return Promise.resolve(null);
    const offset = Math.max(0, Math.min(canonical.length, Math.floor(detail.layerOffset)));
    const context = readingContextForOffset(canonical, offset); if (!context.before && !context.after) return Promise.resolve(null);
    const payload = {kind: 'listening', chapterId: passage.chapterId, passageId: passage.id, contentVersion: book.contentVersion,
      offset: 0, withinParagraph: 0, mode: layer === 'original' ? 'en' : 'zh', variant: layer === 'original' ? (state.variant || 'literal') : layer,
      locatorVersion: 2, layer, ...(target ? {targetLanguage: target} : {}), layerOffset: offset,
      layerFingerprint: sha256Hex(canonical), context, observedAt: new Date().toISOString()};
    pendingListening = payload;
    const send = async () => {
      const current = pendingListening; if (!current) return null;
      try {
        const saved = await api('/api/progress', {...current, baseRevision: listeningRevision});
        if (Number.isInteger(saved.revision)) listeningRevision = saved.revision;
        if (pendingListening === current) pendingListening = null;
        return saved;
      } catch (error) {
        if (error.status === 409) {
          try {
            const fresh = await api('/api/records'); listeningRevision = fresh.listeningPosition?.revision || 0;
            if (pendingListening === current) pendingListening = null;
            const saved = await api('/api/progress', {...current, baseRevision: listeningRevision});
            if (Number.isInteger(saved.revision)) listeningRevision = saved.revision;
            return saved;
          } catch {}
        }
        return null;
      }
    };
    listeningQueue = listeningQueue.catch(() => {}).then(send);
    return listeningQueue;
  }
  function listeningHandoff(source) {
    const listening = source?.listeningPosition; if (!listening) return null;
    const inspection = inspectReadingPositionFor(getBook(), listening); if (!inspection.position) return null;
    const reading = source.position;
    const listeningAt = Date.parse(listening.observedAt || listening.updatedAt || 0) || 0;
    const readingAt = Date.parse(reading?.observedAt || reading?.updatedAt || 0) || 0;
    if (reading && (listeningAt === 0 || listeningAt <= readingAt)) return null;
    return {...inspection.position, revision: Number.isInteger(reading?.revision) ? reading.revision : 0,
      updatedAt: listening.updatedAt || listening.observedAt, mode: listening.mode, variant: listening.variant};
  }

  return {visible: visibleLocator, snapshot: snapshotLayer, viewSwitch: planViewSwitch, variantSwitch: planVariantSwitch,
    targetSwitch: planTargetSwitch, takeSwitch: takeMappedAnchor, exact: locatorForVisible, fallback: fallbackPosition,
    remoteFallback: fallbackForRemote, showRecovery, showRemote: showRemoteRecovery, remoteDecision: resolveRemote,
    recover: handleRecovery, syncListen: syncListeningRevision, adoptListen: adoptListeningRevision,
    saveListening: saveListeningPosition, handoff: listeningHandoff};
}
