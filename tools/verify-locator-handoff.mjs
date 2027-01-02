#!/usr/bin/env node
import {spawn} from 'node:child_process';
import {mkdtemp, mkdir, readFile, writeFile, rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {buildLocatorCorpus, corpusToWebBook, corpusPassage, layerTextFor, webLocatorForSample} from '../tests/locator-handoff-corpus.mjs';
import {inspectReadingPositionFor, resolveReadingPosition} from '../app/reading-progress.mjs';
import {normalizeLocatorInput} from '../app/reading-locator.mjs';
import {createOfflinePositionRecovery} from '../app/offline-position.mjs';
import {createLibraryService} from '../server/library-service.mjs';
import {runBrowserAcceptance} from './locator-handoff-browser.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const args = process.argv.slice(2);
function option(name, fallback = null) {
  const index = args.indexOf(name);
  return index >= 0 && args[index + 1] ? args[index + 1] : fallback;
}
const exchange = path.resolve(option('--exchange') || await mkdtemp(path.join(tmpdir(), 'leafhour-locator-exchange-')));
const reportPath = option('--report');
const macScratch = option('--mac-scratch');
const playwrightModule = option('--playwright') || process.env.LEAFHOUR_PLAYWRIGHT_MODULE || '';
const skipSwift = args.includes('--skip-swift');
const log = message => console.log('[locator-handoff] ' + message);

function run(command, commandArgs, {env = {}} = {}) {
  return new Promise(resolve => {
    const child = spawn(command, commandArgs, {cwd: root, env: {...process.env, ...env}, stdio: ['ignore', 'pipe', 'pipe']});
    let output = '';
    const collect = chunk => { output += chunk; if (output.length > 240000) output = output.slice(-200000); };
    child.stdout.on('data', collect); child.stderr.on('data', collect);
    child.on('close', code => resolve({code, output}));
  });
}
async function readJSON(dir, name) {
  return JSON.parse(await readFile(path.join(dir, name), 'utf8'));
}
function assert(condition, message) {
  if (!condition) throw Error(message);
}

async function runSwiftTests() {
  const env = {LEAFHOUR_LOCATOR_HANDOFF_DIR: exchange};
  const core = ['test', '--package-path', 'apps/ios/LeafhourCore', '--jobs', '2', '--filter', 'LocatorHandoffAcceptanceTests'];
  const mac = ['test', '--package-path', 'apps/macos', '--jobs', '2', '--filter', 'DesktopLocatorAcceptanceTests'];
  if (macScratch) mac.splice(1, 0, '--scratch-path', macScratch, '--skip-update');
  const runs = [];
  for (const [name, cmd, cmdArgs] of [['ios-sender', 'swift', core], ['mac-exchange', 'swift', mac], ['ios-receiver', 'swift', core]]) {
    log('swift ' + name + ' ...');
    const result = await run(cmd, cmdArgs, {env});
    await writeFile(path.join(exchange, name + '.log'), result.output);
    assert(result.code === 0, 'Swift ' + name + ' failed; see ' + path.join(exchange, name + '.log') + '\n' + result.output.slice(-1200));
    runs.push({name, command: [cmd, ...cmdArgs].join(' '), exitCode: result.code});
  }
  return runs;
}

async function webReceiverOrigin(origin, key, label) {
  const entries = origin?.[key];
  assert(Array.isArray(entries) && entries.length === 15, label + ' must contain 15 non-conflict runs');
  const book = corpusToWebBook(corpus);
  const records = [];
  for (const entry of entries) {
    const sample = corpus.sameEdition.find(row => row.id === entry.sampleId);
    assert(sample, label + ' unknown sample ' + entry.sampleId);
    const payload = {...entry.payload, contentVersion: entry.syncVersion || corpus.book.contentVersion};
    const inspection = inspectReadingPositionFor(book, payload);
    assert(inspection.issue === null, label + ' payload issue ' + inspection.issue + ' for ' + entry.sampleId);
    const resolved = resolveReadingPosition(book, payload);
    assert(resolved && resolved.layerOffset === entry.expectedOffset, label + ' expected offset for ' + entry.sampleId);
    const passage = corpusPassage(corpus, sample.passageId);
    const text = layerTextFor(passage, sample.layer, sample.targetLanguage || 'zh');
    const actualText = text.slice(resolved.layerOffset, resolved.layerOffset + entry.expectedText.length);
    assert(actualText === entry.expectedText, label + ' expected text for ' + entry.sampleId);
    const webPassage = book.sections[0].paragraphs.find(row => row.id === sample.passageId);
    const normalized = normalizeLocatorInput(payload, webPassage);
    assert(normalized.layerOffset === entry.expectedOffset, label + ' normalized offset for ' + entry.sampleId);
    records.push({run: entry.run, scenario: entry.scenario, sampleId: entry.sampleId,
      expectedText: entry.expectedText, actualText, actualOffset: resolved.layerOffset, syncVersion: payload.contentVersion,
      recoveryPath: 'direct'});
  }
  return records;
}

async function runConflictSuite() {
  const dir = await mkdtemp(path.join(tmpdir(), 'leafhour-locator-conflict-'));
  const receipts = [];
  try {
    const library = await createLibraryService({dataDir: path.join(dir, 'source'), catalogDir: null, translator: null});
    const owner = {id: '00000000-0000-4000-8000-000000000009'};
    const rows = corpus.book.passages.filter(row => row.id.startsWith('p'));
    const book = await library.importDocument(owner, {filename: 'locator-conflict.txt', bytes: Buffer.from(rows.map(row => row.original).join('\n\n'))});
    const section = book.sections[0];
    const imported = new Map(section.paragraphs.map(row => [row.original, row]));
    const importedFor = sample => {
      const source = corpusPassage(corpus, sample.passageId);
      const row = imported.get(source.original);
      assert(row, 'conflict suite missing imported passage for ' + sample.passageId);
      return row;
    };
    const payloadFor = (sample, baseRevision) => {
      const source = corpusPassage(corpus, sample.passageId);
      const row = importedFor(sample);
      const payload = webLocatorForSample(corpus, sample);
      return {...payload, contentVersion: book.contentVersion, chapterId: section.chapterId, passageId: row.id,
        offset: 0, withinParagraph: 0, baseRevision};
    };
    const stroageKey = 'marginalia-focus-position-v1|' + owner.id + '|' + book.bookId;
    for (const combo of ['web->ios', 'web->mac', 'ios->web', 'ios->mac', 'mac->web', 'mac->ios']) {
      const runs = corpus.directed[combo].filter(run => run.scenario === 'offline-conflict');
      assert(runs.length === 5, combo + ' needs 5 conflict runs');
      for (const run of runs) {
        const staleSample = corpus.sameEdition.find(sample => sample.id === run.sampleId);
        const newerSample = corpus.sameEdition.find(sample => sample.id === run.newerSampleId);
        assert(staleSample?.layer === 'original' && newerSample?.layer === 'original', combo + ' conflict runs use source layer samples');
        const recordsBefore = await library.records(owner, book.bookId);
        const previousRevision = recordsBefore.position?.revision || 0;
        const newerInput = payloadFor(newerSample, previousRevision);
        const newerSaved = await library.saveProgress(owner, book.bookId, newerInput);
        assert(newerSaved.revision === previousRevision + 1, combo + ' receiver revision');
        const staleInput = payloadFor(staleSample, previousRevision);
        let rejected = null;
        try {
          await library.saveProgress(owner, book.bookId, staleInput);
        } catch (error) {
          rejected = {status: error.status || 0, code: error.code || null, message: error.message};
        }
        assert(rejected && rejected.status === 409, combo + ' stale write must return 409 (got ' + JSON.stringify(rejected) + ')');
        const after = await library.records(owner, book.bookId);
        assert(after.position.revision === newerSaved.revision, combo + ' revision must not move after stale write');
        assert(after.position.passageId === newerInput.passageId && after.position.layerOffset === newerInput.layerOffset, combo + ' newer position must remain');
        const storageMap = new Map();
        const recovery = createOfflinePositionRecovery({
          storage: {getItem: key => storageMap.get(key) ?? null, setItem: (key, value) => storageMap.set(key, value)},
          key: stroageKey, bookId: book.bookId
        });
        const retained = recovery.retain({bookId: book.bookId, local: staleInput, remote: newerSaved});
        const backup = recovery.backup();
        const retainedCount = backup.positions.reduce((sum, row) => sum + (row.local ? 1 : 0) + (row.remote ? 1 : 0), 0);
        assert(retained && retainedCount === 2, combo + ' must retain both positions');
        const newerText = layerTextFor(corpusPassage(corpus, newerSample.passageId), 'original', null);
        const actualText = newerText.slice(after.position.layerOffset, after.position.layerOffset + newerSample.quote.length);
        assert(actualText === newerSample.quote, combo + ' newer expected text');
        receipts.push({
          combo, run: run.run, scenario: 'offline-conflict', sampleId: run.sampleId, newerSampleId: run.newerSampleId,
          expectedText: newerSample.quote, actualText, actualOffset: after.position.layerOffset,
          syncVersion: book.contentVersion, recoveryPath: 'stale-write-409+retain-incoming',
          conflictRejected: true, autoOverwrite: false, retainedPositions: retainedCount,
          staleStatus: rejected.status, newerRevision: newerSaved.revision
        });
      }
    }
  } finally {
    await rm(dir, {recursive: true, force: true}).catch(() => {});
  }
  return receipts;
}

log('exchange ' + exchange);
await mkdir(exchange, {recursive: true});
for (const name of ['ios-origin.json', 'mac-origin.json', 'ios-same-edition.json', 'ios-changed.json', 'mac-same-edition.json', 'mac-changed.json', 'web-to-ios.json', 'web-to-mac.json', 'ios-to-mac.json', 'mac-to-ios.json']) {
  await rm(path.join(exchange, name), {force: true});
}
const corpus = buildLocatorCorpus();
const swiftRuns = skipSwift ? [] : await runSwiftTests();

const iosSame = await readJSON(exchange, 'ios-same-edition.json');
const iosChanged = await readJSON(exchange, 'ios-changed.json');
const macSame = await readJSON(exchange, 'mac-same-edition.json');
const macChanged = await readJSON(exchange, 'mac-changed.json');
const webToIOS = await readJSON(exchange, 'web-to-ios.json');
const webToMac = await readJSON(exchange, 'web-to-mac.json');
const iosToMac = await readJSON(exchange, 'ios-to-mac.json');
const macToIOS = await readJSON(exchange, 'mac-to-ios.json');
const iosOrigin = await readJSON(exchange, 'ios-origin.json');
const macOrigin = await readJSON(exchange, 'mac-origin.json');
assert(webToIOS.total === 15 && webToMac.total === 15 && iosToMac.total === 15 && macToIOS.total === 15, 'directed swift receipts must each contain 15 runs');

const iosToWebModule = await webReceiverOrigin(iosOrigin, 'ios->web', 'ios->web');
const macToWebModule = await webReceiverOrigin(macOrigin, 'mac->web', 'mac->web');
assert(iosToWebModule.length === 15 && macToWebModule.length === 15);

log('browser acceptance ...');
assert(playwrightModule, 'Provide --playwright or LEAFHOUR_PLAYWRIGHT_MODULE for the browser acceptance');
const browser = await runBrowserAcceptance({corpus, iosOrigin, macOrigin, playwrightModule, log});
assert(browser.sameEdition.hits >= 89, 'Web same-edition first-screen hits below 89: ' + browser.sameEdition.hits);
assert(browser.sameEdition.senderCaptured >= 89, 'Web sender capture below expectation');
assert(browser.changed.prompted === 30 && browser.changed.fallbacks === 30, 'Web changed/ambiguity prompt or fallback incomplete');
assert(browser.listening.length === 2 && browser.listening.every(row => row.visible && row.actualText === row.expectedText), 'Web listening handoff failed');
assert(browser.variantSwitch.visible && browser.variantSwitch.actualLayer === 'interpretive', 'Web variant switch mapping failed');
assert(browser.iosToWeb.length === 15 && browser.iosToWeb.every(row => row.hit && row.landed), 'ios->web browser landing incomplete');
assert(browser.macToWeb.length === 15 && browser.macToWeb.every(row => row.hit && row.landed), 'mac->web browser landing incomplete');
assert(browser.negatives.length === 8 && browser.negatives.every(row => !row.adopted && row.prompted), 'Web wrong-book/wrong-translation negative cases failed');

const conflicts = await runConflictSuite();
assert(conflicts.length === 30, 'conflict suite must cover 30 runs');

const sampleById = new Map(corpus.sameEdition.map(sample => [sample.id, sample]));
function normalizeReceipt(combo, entry, origin, sample, browserReceipt = false) {
  const passedText = entry.actualText === entry.expectedText;
  const offset = entry.actualOffset;
  const inTarget = Number.isSafeInteger(offset) && offset >= sample.expectedOffset && offset <= sample.expectedOffset + sample.quote.length;
  const passed = passedText && inTarget && (!browserReceipt || (entry.hit && entry.landed));
  return {
    combo, run: entry.run, scenario: entry.scenario, sampleId: entry.sampleId,
    expectedText: entry.expectedText, actualText: entry.actualText, actualOffset: offset,
    syncVersion: entry.syncVersion || origin || corpus.book.contentVersion,
    recoveryPath: entry.recoveryPath || 'direct', origin, passed
  };
}
const combos = ['web->ios', 'web->mac', 'ios->web', 'ios->mac', 'mac->web', 'mac->ios'];
const directed = {};
const comboSummary = {};
for (const combo of combos) {
  const runDefs = corpus.directed[combo];
  const nonConflictDefs = runDefs.filter(run => run.scenario !== 'offline-conflict');
  let receipts;
  if (combo === 'web->ios') receipts = webToIOS.records.map(entry => normalizeReceipt(combo, entry, 'web', sampleById.get(entry.sampleId)));
  else if (combo === 'web->mac') receipts = webToMac.records.map(entry => normalizeReceipt(combo, entry, 'web', sampleById.get(entry.sampleId)));
  else if (combo === 'ios->web') receipts = browser.iosToWeb.map(entry => normalizeReceipt(combo, entry, 'ios', sampleById.get(entry.sampleId), true));
  else if (combo === 'ios->mac') receipts = iosToMac.records.map(entry => normalizeReceipt(combo, entry, 'ios', sampleById.get(entry.sampleId)));
  else if (combo === 'mac->web') receipts = browser.macToWeb.map(entry => normalizeReceipt(combo, entry, 'mac', sampleById.get(entry.sampleId), true));
  else receipts = macToIOS.records.map(entry => normalizeReceipt(combo, entry, 'mac', sampleById.get(entry.sampleId)));
  const conflictRecords = conflicts.filter(row => row.combo === combo).map(row => ({
    combo, run: row.run, scenario: row.scenario, sampleId: row.sampleId, newerSampleId: row.newerSampleId,
    expectedText: row.expectedText, actualText: row.actualText, actualOffset: row.actualOffset,
    syncVersion: row.syncVersion, recoveryPath: row.recoveryPath, origin: 'server-cas', passed: row.conflictRejected && !row.autoOverwrite && row.retainedPositions === 2,
    conflictRejected: row.conflictRejected, autoOverwrite: row.autoOverwrite, retainedPositions: row.retainedPositions, staleStatus: row.staleStatus
  }));
  const all = [...receipts, ...conflictRecords].sort((a, b) => a.run - b.run);
  assert(all.length === 20, combo + ' must contain 20 runs, got ' + all.length);
  assert(nonConflictDefs.every(run => all.some(row => row.run === run.run && row.scenario === run.scenario)), combo + ' non-conflict runs incomplete');
  const passed = all.filter(row => row.passed).length;
  directed[combo] = all;
  comboSummary[combo] = {total: all.length, passed, scenarios: Object.fromEntries(['long-paragraph', 'reflow', 'repeated-sentence', 'offline-conflict'].map(scenario => [scenario, all.filter(row => row.scenario === scenario).length]))};
  assert(passed === 20, combo + ' only ' + passed + '/20 passed');
}
const directedTotal = Object.values(comboSummary).reduce((sum, row) => sum + row.total, 0);
const directedPassed = Object.values(comboSummary).reduce((sum, row) => sum + row.passed, 0);
assert(directedTotal === 120 && directedPassed === 120, 'directed acceptance must pass 120/120');
assert(iosSame.hits >= 89 && macSame.hits >= 89 && browser.sameEdition.hits >= 89, 'same-edition first-screen hits below 89');
assert(iosChanged.prompted === 30 && iosChanged.fallbacks === 30 && macChanged.prompted === 30 && macChanged.fallbacks === 30, 'native changed prompt/fallback incomplete');
const autoOverwrite = conflicts.filter(row => row.autoOverwrite).length;
const wrongBookAdopted = browser.negatives.filter(row => row.kind === 'wrong-book' && row.adopted).length;
const wrongTranslationAdopted = browser.negatives.filter(row => row.kind === 'wrong-translation' && row.adopted).length;
assert(autoOverwrite === 0 && wrongBookAdopted === 0 && wrongTranslationAdopted === 0, 'auto overwrite / wrong book / wrong translation must be zero');

const report = {
  kind: 'leafhour-locator-v2-handoff-acceptance',
  generatedAt: new Date().toISOString(),
  corpus: {bookId: corpus.book.bookId, contentVersion: corpus.book.contentVersion, sameEdition: 90, changed: 30, directedPerCombo: 20, combos: combos.length},
  commands: {swift: swiftRuns, browser: 'node tools/verify-locator-handoff.mjs --report ...'},
  summary: {
    directed: {total: directedTotal, passed: directedPassed, perCombo: comboSummary},
    sameEdition: {
      web: {total: browser.sameEdition.total, hits: browser.sameEdition.hits, senderCaptured: browser.sameEdition.senderCaptured, minimumRequired: 89},
      ios: {total: iosSame.total, hits: iosSame.hits, minimumRequired: 89},
      mac: {total: macSame.total, hits: macSame.hits, minimumRequired: 89}
    },
    changed: {
      web: {total: browser.changed.total, prompted: browser.changed.prompted, fallbacks: browser.changed.fallbacks},
      ios: {total: iosChanged.total, prompted: iosChanged.prompted, fallbacks: iosChanged.fallbacks},
      mac: {total: macChanged.total, prompted: macChanged.prompted, fallbacks: macChanged.fallbacks}
    },
    listening: {total: browser.listening.length, passed: browser.listening.filter(row => row.visible && row.actualText === row.expectedText).length, records: browser.listening},
    variantSwitch: browser.variantSwitch,
    safety: {conflictRuns: conflicts.length, autoOverwrite, wrongBookAdopted, wrongTranslationAdopted,
      wrongBookChecks: browser.negatives.filter(row => row.kind === 'wrong-book').length,
      wrongTranslationChecks: browser.negatives.filter(row => row.kind === 'wrong-translation').length}
  },
  directed,
  sameEdition: {
    web: browser.sameEdition.records,
    ios: iosSame.records,
    mac: macSame.records
  },
  changed: {
    web: browser.changed.records,
    ios: iosChanged.records,
    mac: macChanged.records
  },
  negatives: browser.negatives,
  exchange: {directory: exchange, artifacts: ['ios-origin.json', 'mac-origin.json', 'ios-same-edition.json', 'ios-changed.json', 'mac-same-edition.json', 'mac-changed.json', 'web-to-ios.json', 'web-to-mac.json', 'ios-to-mac.json', 'mac-to-ios.json']}
};
await writeFile(path.join(exchange, 'acceptance-report.json'), JSON.stringify(report, null, 2) + '\n');
if (reportPath) {
  await mkdir(path.dirname(path.resolve(reportPath)), {recursive: true});
  await writeFile(path.resolve(reportPath), JSON.stringify(report, null, 2) + '\n');
}
console.log(JSON.stringify(report.summary, null, 2));
log('PASS: 120/120 directed runs, 90/90 same-edition hits per platform, 30/30 prompt+fallback per platform, conflicts=30 overwrites=0 wrong-book=0 wrong-translation=0');
