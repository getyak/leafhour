import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {mkdtemp,mkdir,writeFile,readFile,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {spawnSync} from 'node:child_process';
import {collectCopy} from '../scripts/copy-inventory.mjs';
import {exportCopy} from '../scripts/export-copy.mjs';

const module=await import('../scripts/copy-ledger.mjs').catch(()=>({}));
const hash=value=>createHash('sha256').update(value).digest('hex');
const locales=['en','zh-Hans','zh-Hant','ja'];
const evidenceFile='docs/verification/get-218/copy-decisions.json';
const enJaEvidenceFile='docs/verification/2026-11-10-en-ja-reading-flow/copy-decisions.json';
const publicIdentityEvidenceFile='docs/verification/2026-11-11-get-202-public-identity/copy-decisions.json';
const webConsentAudioEvidenceFile='docs/verification/2026-11-11-get-486-web-consent-audio/copy-decisions.json';
const sourceLanguageEvidenceFile='docs/verification/2026-11-11-get-486-web-consent-audio/source-language-copy-decisions.json';
const consentRevisionEvidenceFile='docs/verification/2026-11-11-get-486-web-consent-audio/consent-revision-copy-decisions.json';
const audioContinuationEvidenceFile='docs/verification/2026-11-11-get-486-web-consent-audio/audio-continuation-copy-decisions.json';
const guideLanguageEvidenceFile='docs/verification/2026-11-11-get-486-web-consent-audio/guide-language-copy-decisions.json';
const guideLegacyCacheEvidenceFile='docs/verification/2026-11-11-get-486-web-consent-audio/guide-legacy-cache-copy-decisions.json';
const sourceNarrationEvidenceFile='docs/verification/2026-11-11-get-486-cloud-followup/source-narration-copy-decisions.json';
const pausedResumeEvidenceFile='docs/verification/2026-11-11-get-202-paused-resume/copy-decisions.json';
const readyClipEvidenceFile='docs/verification/2026-11-11-get-486-ready-clip-prefetch/copy-decisions.json';
const sourceNarrationRenewalKeys=['audio.autoPrepareFirstChapter','audio.autoPrepareFirstChapterPolicy','audio.queued','audio.nextPreparationFailed'];
const get486EvidenceFiles=[webConsentAudioEvidenceFile,sourceLanguageEvidenceFile,consentRevisionEvidenceFile,audioContinuationEvidenceFile,guideLanguageEvidenceFile,guideLegacyCacheEvidenceFile];
const sourceLanguageRenewalKeys=['translation.savedNotice','translation.backgroundSaved','reader.b1.importUnconfirmed','reader.b1.importRefreshFailed','reader.b1.imported','reader.b1.importFailed','audio.autoPrepareFirstChapter','audio.autoPrepareFirstChapterPolicy'];
const webConsentAudioNewKeys=['guide.consentRequired','guide.allowAndPrepare','audio.queued'];
const webConsentAudioRenewalKeys=['audio.autoPrepareFirstChapter','audio.autoPrepareFirstChapterPolicy'];
const webConsentImportKeys=['reader.b1.importUnconfirmed','reader.b1.importRefreshFailed','reader.b1.imported','reader.b1.importFailed'];
const webConsentCompanionKeys=['companion.enable','companion.disable','companion.bubble','companion.unread','companion.continue','companion.enableFailed','companion.settingsFailed'];
const enJaContextKeys=['portal.upload.choose','portal.upload.explanation','portal.upload.intro','portal.upload.retry','portal.upload.storing','reader.b1.importUnconfirmed','reader.b1.importRefreshFailed','reader.b1.imported','reader.b1.importFailed','audio.autoPrepareFirstChapter','audio.autoPrepareFirstChapterPolicy','prefs.help','prefs.typeface.kai','reader.settings.details','prefs.saveFailed','reader.defaults.failed','translation.savedNotice','translation.backgroundSaved','reader.shell.backupPending','reader.session.markFailed'];
// Historical supplement proofs use their fixed predecessor contexts.
// Production export and the current-source test below never use these hashes.
const historicalContext=JSON.parse(await readFile(new URL('../docs/copy/fixtures/2026-11-11-pre-sidebar-context.json',import.meta.url),'utf8'));
const evidenceContext=JSON.parse(await readFile(new URL('../docs/copy/fixtures/2026-11-11-pre-evidence-consumers.json',import.meta.url),'utf8'));
const readerControlsContext=JSON.parse(await readFile(new URL('../docs/copy/fixtures/2026-11-12-pre-reader-controls.json',import.meta.url),'utf8'));
const globalReadingContext=JSON.parse(await readFile(new URL('../docs/copy/fixtures/2026-11-12-pre-global-reading.json',import.meta.url),'utf8'));
const cachedResumeContext=JSON.parse(await readFile(new URL('../docs/copy/fixtures/2026-11-12-pre-cached-resume-context.json',import.meta.url),'utf8'));
const readingAuditContext=JSON.parse(await readFile(new URL('../docs/copy/fixtures/2026-11-20-pre-reading-audit-context.json',import.meta.url),'utf8'));
test('reader-controls history pins the actual predecessor without renewing current approvals',()=>{
 assert.equal(readerControlsContext.sourceCommit,'843dacdd2b80ad50b6e6e761cc6bf04a91ba6e7a');
 assert.equal(readerControlsContext.contextSha256,'de6157dcc7dc9d899d00037b6d81c5ad93867dfb77d3fc44157de68875abce50');
 assert.equal(hash(JSON.stringify(readerControlsContext.context)),readerControlsContext.contextSha256);
 assert.deepEqual(Object.keys(readerControlsContext.context.consumers),['close','export','audioBootstrap.metadataFailed']);
 assert.deepEqual(readerControlsContext.context.reopenedPairs,[],'no current approval is invented by a historical fixture');
});
async function historicalReviewInventory(root){
  const inventory=await collectCopy({root});
  for(const item of globalReadingContext.context.missingItems)inventory.items.push(structuredClone(item));
  for(const [key,values]of Object.entries(globalReadingContext.context.values))inventory.items.find(row=>row.id===key).values=structuredClone(values);
  for(const frozen of [...readingAuditContext.context.sourceFiles,...readerControlsContext.context.sourceFiles,...globalReadingContext.context.sourceFiles,...cachedResumeContext.context.sourceFiles,...evidenceContext.context.sourceFiles,...historicalContext.context.sourceFiles]){
    const input=inventory.source.inputs.find(row=>row.file===frozen.file);assert.ok(input);input.sha256=frozen.sha256;
  }
  for(const [key,consumers] of Object.entries({...readingAuditContext.context.consumers,...readerControlsContext.context.consumers,...globalReadingContext.context.consumers,...evidenceContext.context.consumers,...historicalContext.context.consumers})){
    const item=inventory.items.find(row=>row.id===key);assert.ok(item);item.consumers=structuredClone(consumers);
  }
  return inventory;
}
async function historicalSourceHash(root,file){
  return readerControlsContext.context.sourceFiles.find(row=>row.file===file)?.sha256||historicalContext.context.sourceFiles.find(row=>row.file===file)?.sha256||cachedResumeContext.context.sourceFiles.find(row=>row.file===file)?.sha256||globalReadingContext.context.sourceFiles.find(row=>row.file===file)?.sha256||readingAuditContext.context.sourceFiles.find(row=>row.file===file)?.sha256||hash(await readFile(path.join(root,file)));
}
test('global reading historical fixture pins its actual predecessor without renewing current approvals',()=>{
 assert.equal(globalReadingContext.sourceCommit,'21abc33a0a7e726f37f43ea69c5aeb3e121ea2d5');
 assert.equal(globalReadingContext.contextSha256,'53971bda4a1310c7ae255ef148389fc2ae0df7b193eb7328a12331263eea13d5');
 assert.equal(hash(JSON.stringify(globalReadingContext.context)),globalReadingContext.contextSha256);
 assert.deepEqual(Object.keys(globalReadingContext.context.values),['chat.entry','open','close','dg']);
});
test('reading-evidence historical context fixture pins only the unchanged predecessor context',()=>{
 assert.equal(evidenceContext.sourceCommit,'a5d061c56a779a90855a705503e3ce6fa12309dc');
 assert.equal(evidenceContext.contextSha256,'75015d92c798079538f71bfca54c3d42c754cf1a600595b9df157875eba94642');
 assert.equal(hash(JSON.stringify(evidenceContext.context)),evidenceContext.contextSha256);
 assert.deepEqual(Object.keys(evidenceContext.context.consumers),['portal.empty.uploadHelp']);
 assert.deepEqual(evidenceContext.context.sourceFiles,[{file:'server/reader-chat.mjs',sha256:'c498ba06f0293f849a057723705e4f179fd14ec574f830b3f96ffa81111a602e'}]);
});
test('cached-resume historical fixture preserves the sixteen unrenewed copy bindings',()=>{
 assert.equal(cachedResumeContext.sourceCommit,'21abc33a0a7e726f37f43ea69c5aeb3e121ea2d5');
 assert.equal(cachedResumeContext.contextSha256,'e478404e4967b13f0c884569a632f16eeaf8f669773d9410a83121507cbe9734');
 assert.equal(hash(JSON.stringify(cachedResumeContext.context)),cachedResumeContext.contextSha256);
 assert.deepEqual(cachedResumeContext.context.sourceFiles,[{file:'app/book-audio-playback.mjs',sha256:'af4edd54e340432d1068d1421c5b82de8184d8a71e364f19052d3322536647cf'}]);
 assert.deepEqual(cachedResumeContext.context.reopenedPairs.map(row=>[row.key,row.locale]),sourceNarrationRenewalKeys.flatMap(key=>locales.map(locale=>[key,locale])));
});
test('current sidebar sources reopen exact context bindings without renewing historical approval',async()=>{
  const root=fileURLToPath(new URL('../',import.meta.url)),inventory=await collectCopy({root});
  await module.loadCopyLedger({root,inventory});
  const ledger=JSON.parse(await readFile(path.join(root,'docs/copy/copy-ledger.json'),'utf8'));
  const pair=row=>JSON.stringify([row.key,row.locale]),context=historicalContext.context;
  assert.equal(historicalContext.sourceCommit,'3793ac186531de99b31d191d7bd67fdb5ff52be6');
  assert.equal(historicalContext.contextSha256,'1ff8a9466b9d9c20b5ce8f6b3fcfa1163247339b7a982556415e8a018c53a263');
  assert.equal(hash(JSON.stringify(context)),historicalContext.contextSha256);
  assert.equal(context.reopenedPairs.length,41);assert.equal(context.originalUnknownPairs.length,60);
  const prior=new Set(context.originalUnknownPairs.map(pair)),reopened=inventory.auditLedger.reopened;
  assert.equal(readingAuditContext.sourceCommit,'481eb2e188daa03a6795afd382e7a3831e11fc2c');
  assert.equal(readingAuditContext.contextSha256,'20a371597064b7142029ceca5129995ced094376be8c42b0d979a7b89f37b389');
  assert.equal(hash(JSON.stringify(readingAuditContext.context)),readingAuditContext.contextSha256);
  assert.deepEqual(reopened.filter(row=>prior.has(pair(row))).map(({key,locale,reasons})=>({key,locale,reasons})),context.originalUnknownPairs);
  const fresh=reopened.filter(row=>!prior.has(pair(row)));
  assert.deepEqual(fresh.map(pair).sort(),[...new Set([...globalReadingContext.context.reopenedPairs,...cachedResumeContext.context.reopenedPairs].filter(row=>!prior.has(pair(row))).map(pair))].sort());
  for(const expected of [...context.reopenedPairs,...cachedResumeContext.context.reopenedPairs]){
    const current=fresh.find(row=>pair(row)===pair(expected)),item=inventory.items.find(row=>row.id===expected.key);
    assert.equal(item.localeReviews[expected.locale].state,'unknown');
    assert.equal(item.values[expected.locale].sha256,expected.valueSha256,'wording drift must not masquerade as context-only drift');
    assert.ok(current.reasons.every(reason=>['consumer locations changed','source context changed or incomplete'].includes(reason)));
    const record=[...ledger.catalogueReviews,...ledger.catalogueRevisions].filter(row=>pair(row)===pair(expected)).at(-1);
    assert.equal(record.evidence.recordSha256,expected.evidenceSha256,'context drift must not silently replace review evidence');
  }
  for(const frozen of [...context.sourceFiles,...cachedResumeContext.context.sourceFiles,...readingAuditContext.context.sourceFiles])assert.notEqual(inventory.source.inputs.find(row=>row.file===frozen.file).sha256,frozen.sha256,'current approval uses physical source bytes, never the historical fixture');
});
function fixture(){
  const evidence=locales.map(locale=>({file:'app/ui-catalogs/'+locale+'.mjs',key:'a',locale,after:'Same',surface:'reader',trigger:'open details',handling:'rewrite',rationale:'Preserve the original and review boundaries.'}));
  const consumers=[{file:'app/view.mjs',line:1,column:1}];
  const inventory={locales,items:['a','b'].map(id=>({id,values:Object.fromEntries(locales.map(locale=>[locale,{file:'app/ui-catalogs/'+locale+'.mjs',value:'Same',sha256:hash('Same')}])),consumers:structuredClone(consumers),missingLocales:[],duplicates:[],review:{state:'unreviewed',classification:'unknown',surface:'unknown',trigger:'unknown',decision:'unknown'}})),source:{inputs:[{file:'app/view.mjs',sha256:hash('show details')}]},counts:{catalogueKeys:2,localeValues:8,reviewedItems:0,unreviewedItems:2}};
  const ledger={schemaVersion:1,catalogueReviews:evidence.map((entry,index)=>({key:'a',locale:entry.locale,file:entry.file,valueSha256:hash('Same'),context:{consumersSha256:hash(JSON.stringify(consumers)),files:[{file:'app/view.mjs',sha256:hash('show details')}]},evidence:{file:evidenceFile,index,recordSha256:hash(JSON.stringify(entry))},review:{by:'agent',surface:'reader',trigger:'open details',classifications:['A','E'],decision:'preserve',rationale:'Retain the source and review facts for explicit details.'}})),structuralDecisions:[]};
  return {inventory,ledger,evidence:{[evidenceFile]:evidence}};
}
function apply(f){assert.equal(typeof module.applyCopyLedger,'function','source-bound ledger implementation is required');return module.applyCopyLedger(f);}
function appendRevision(f,previous=f.ledger.catalogueReviews[0]){
  const file='docs/verification/review-revision/copy-decisions.json',records=f.evidence[file]??=[];
  const record={key:previous.key,locale:previous.locale,file:previous.file,after:'Same',decision:'preserve',reviewedBy:'agent',humanReviewed:false};
  const row={...structuredClone(previous),supersedesSha256:hash(JSON.stringify(previous)),evidence:{file,index:records.length,recordSha256:hash(JSON.stringify(record))}};
  records.push(record);(f.ledger.catalogueRevisions??=[]).push(row);return row;
}

test('review revisions explicitly renew drifted context and retain every predecessor',()=>{
  const f=fixture(),original=structuredClone(f.ledger.catalogueReviews);
  f.inventory.source.inputs[0].sha256=hash('new inspected control behavior');
  for(const previous of f.ledger.catalogueReviews){const row=appendRevision(f,previous);row.context.files[0].sha256=f.inventory.source.inputs[0].sha256;}
  apply(f);
  assert.equal(f.inventory.items[0].review.state,'reviewed');
  assert.deepEqual(f.ledger.catalogueReviews,original,'renewal never rewrites historical decisions');
  assert.equal(f.inventory.auditLedger.superseded.length,4);
  assert.ok(f.inventory.auditLedger.superseded.every(row=>row.state==='superseded'&&row.historicalEvidence==='verified'));
  assert.equal(f.inventory.auditLedger.reopened.length,0);
  assert.equal(f.inventory.auditLedger.catalogueRecordCount,8);
  assert.equal(f.inventory.auditLedger.effectiveCatalogueRecordCount,4);
  assert.equal(f.inventory.auditLedger.humanReviewed,false);
});

test('review revision loader reads new evidence even when no original record references its file',async t=>{
  const f=fixture(),row=appendRevision(f),root=await mkdtemp(path.join(tmpdir(),'copy-revision-'));
  t.after(()=>rm(root,{recursive:true,force:true}));
  const files={'docs/copy/copy-ledger.json':f.ledger,...f.evidence};
  for(const [file,value]of Object.entries(files)){await mkdir(path.dirname(path.join(root,file)),{recursive:true});await writeFile(path.join(root,file),JSON.stringify(value));}
  await module.loadCopyLedger({root,inventory:f.inventory});
  assert.equal(f.inventory.items[0].localeReviews.en.state,'reviewed');
  assert.equal(f.inventory.items[0].localeReviews.en.evidence.file,row.evidence.file);
  assert.equal(f.inventory.auditLedger.superseded.length,1);
  assert.equal(f.inventory.auditLedger.reopened.length,0);
});

test('review revisions support an exact linear history rather than last-write-wins',()=>{
  const f=fixture(),first=appendRevision(f),second=appendRevision(f,first);apply(f);
  assert.equal(f.inventory.items[0].review.state,'reviewed');
  assert.equal(second.supersedesSha256,hash(JSON.stringify(first)));
  assert.equal(f.inventory.auditLedger.superseded.length,2);
  assert.equal(f.inventory.auditLedger.superseded[1].collection,'catalogueRevisions');
  assert.equal(f.inventory.counts.reviewedLocaleValues+f.inventory.auditLedger.superseded.length,6);
});

for(const [name,damage]of [
  ['missing adjudication',row=>{delete row.review;}],
  ['damaged evidence hash',row=>{row.evidence.recordSha256='0'.repeat(64);}],
  ['missing context',row=>{delete row.context;}]
])test('a valid successor cannot conceal an invalid intermediate revision: '+name,()=>{
  const f=fixture(),first=appendRevision(f);damage(first);
  const second=appendRevision(f,first),valid=f.ledger.catalogueReviews[0];
  second.review=structuredClone(valid.review);second.context=structuredClone(valid.context);
  apply(f);
  assert.equal(f.inventory.items[0].localeReviews.en.state,'unknown');
  assert.ok(f.inventory.auditLedger.reopened.some(row=>row.index===0&&row.collection==='catalogueRevisions'));
  assert.ok(f.inventory.auditLedger.reopened.some(row=>row.index===1&&row.collection==='catalogueRevisions'));
});

test('a valid historical revision can be renewed after its source context drifts',()=>{
  const f=fixture(),first=appendRevision(f);
  f.inventory.source.inputs[0].sha256=hash('newly inspected source');
  const second=appendRevision(f,first);second.context.files[0].sha256=f.inventory.source.inputs[0].sha256;
  apply(f);
  assert.equal(f.inventory.items[0].localeReviews.en.state,'reviewed');
  assert.equal(f.inventory.auditLedger.reopened.length,3,'the other three locales have not renewed their drifted source context');
  assert.ok(f.inventory.auditLedger.reopened.every(row=>row.locale!=='en'));
  assert.equal(f.inventory.auditLedger.superseded.length,2);
});

for(const [name,mutate]of [
  ['missing predecessor hash',row=>{delete row.supersedesSha256;}],
  ['wrong predecessor hash',row=>{row.supersedesSha256='0'.repeat(64);}],
  ['changed locale with an equal value',row=>{row.locale='ja';}],
  ['stale new evidence',row=>{row.evidence.recordSha256='0'.repeat(64);}],
  ['stale new source context',row=>{row.context.files[0].sha256=hash('outdated source');}],
  ['missing new adjudication',row=>{delete row.review;}]
])test('review revision fails closed without old-approval fallback: '+name,()=>{
  const f=fixture(),row=appendRevision(f);mutate(row);apply(f);
  assert.equal(f.inventory.items[0].review.state,'unreviewed');
  assert.ok(f.inventory.auditLedger.reopened.length>0);
});

test('review revision cannot introduce a cross-key approval from an equal-valued predecessor',()=>{
  const f=fixture(),row=appendRevision(f);row.key='b';apply(f);
  assert.equal(f.inventory.items[1].review.state,'unreviewed');
  assert.equal(f.inventory.items[0].review.state,'reviewed');
  assert.match(f.inventory.auditLedger.reopened[0].reasons.join(' '),/unique predecessor/);
});

test('a forked review revision poisons that key/locale instead of choosing one branch',()=>{
  const f=fixture(),row=appendRevision(f);f.ledger.catalogueRevisions.push(structuredClone(row));apply(f);
  assert.equal(f.inventory.items[0].localeReviews.en.state,'unknown');
  assert.equal(f.inventory.items[0].review.state,'unreviewed');
  assert.ok(f.inventory.auditLedger.reopened.some(row=>row.reasons.some(reason=>/predecessor hash/.test(reason))));
});

test('review revisions cannot repair ambiguous original duplicates by picking one',()=>{
  const f=fixture();f.ledger.catalogueReviews.push(structuredClone(f.ledger.catalogueReviews[0]));appendRevision(f);apply(f);
  assert.equal(f.inventory.items[0].review.state,'unreviewed');
  assert.equal(f.inventory.auditLedger.superseded.length,0);
});

test('malformed review revision collections are rejected rather than ignored',()=>{
  for(const value of [null,{},'ignored']){const f=fixture();f.ledger.catalogueRevisions=value;assert.throws(()=>apply(f),/Invalid catalogue review revisions/);}
});

test('all four exact locale decisions review only their own key; denominator is current inventory',()=>{
  const f=fixture();apply(f);
  assert.equal(f.inventory.counts.reviewedItems,1);
  assert.equal(f.inventory.counts.unreviewedItems,1);
  assert.equal(f.inventory.counts.reviewedLocaleValues,4);
  assert.equal(f.inventory.items[0].review.by,'agent');
  assert.equal(f.inventory.items[1].review.state,'unreviewed');
  assert.equal(f.inventory.items[1].review.classification,'unknown');
  f.inventory.items.push({...structuredClone(f.inventory.items[1]),id:'new-key'});
  apply(f);
  assert.equal(f.inventory.counts.catalogueKeys,3);
  assert.equal(f.inventory.counts.unreviewedItems,2,'new keys never inherit a fixed denominator');
});
for(const [name,change] of [
  ['changed value even with an old declared hash',f=>{f.inventory.items[0].values.en.value='Changed';}],
  ['cross-key equal value',f=>{f.ledger.catalogueReviews[0].key='b';}],
  ['cross-locale equal value',f=>{f.ledger.catalogueReviews[0].locale='ja';}],
  ['wrong source catalogue',f=>{f.ledger.catalogueReviews[0].file='app/ui-catalogs/ja.mjs';}],
  ['stale evidence record',f=>{f.evidence[evidenceFile][0].trigger='something else';}],
  ['deleted evidence reference',f=>{delete f.evidence[evidenceFile];}],
  ['consumer position changed',f=>{f.inventory.items[0].consumers[0].line=2;}],
  ['consumer list expanded',f=>{f.inventory.items[0].consumers.push({file:'app/other.mjs',line:1,column:1});}],
  ['same copy but changed behavior source',f=>{f.inventory.source.inputs[0].sha256=hash('show on selection');}],
  ['missing context file',f=>{f.inventory.source.inputs=[];}],
  ['empty context binding',f=>{f.ledger.catalogueReviews[0].context.files=[];}],
  ['missing agent attribution',f=>{delete f.ledger.catalogueReviews[0].review.by;}],
  ['missing trigger rationale',f=>{f.ledger.catalogueReviews[0].review.rationale='';}],
])test(name+' reopens unknown and never grants a whole-key review',()=>{
  const f=fixture();change(f);apply(f);
  assert.equal(f.inventory.items[0].review.state,'unreviewed');
  assert.equal(f.inventory.items[0].review.classification,'unknown');
  assert.ok(f.inventory.auditLedger.reopened.length>0);
});
test('duplicate locale records invalidate both instead of accepting whichever is last',()=>{
  const f=fixture();f.ledger.catalogueReviews.push(structuredClone(f.ledger.catalogueReviews[0]));apply(f);
  assert.equal(f.inventory.items[0].localeReviews.en.state,'unknown');
  assert.equal(f.inventory.counts.reviewedItems,0);
});
test('missing one language stays partial with every remaining locale state visible',()=>{
  const f=fixture();f.ledger.catalogueReviews.pop();apply(f);
  assert.equal(f.inventory.counts.reviewedLocaleValues,3);
  assert.equal(f.inventory.counts.reviewedItems,0);
  assert.equal(f.inventory.items[0].localeReviews.ja.state,'unknown');
});
test('structural decisions keep historical evidence separate from current unknown and never count as catalogue',()=>{
  const f=fixture();const decision={file:'app/view.mjs',key:'removed routine shell',after:null,handling:'delete',surface:'chapter',trigger:'ordinary reading',rationale:'Heading already identifies the page.'};
  f.evidence[evidenceFile].push(decision);
  f.ledger.structuralDecisions.push({id:'get218-structure-4',evidence:{file:evidenceFile,index:4,recordSha256:hash(JSON.stringify(decision))},by:'agent',surface:decision.surface,trigger:decision.trigger,rationale:decision.rationale});
  apply(f);
  assert.equal(f.inventory.auditLedger.structuralDecisions[0].historicalEvidence,'verified');
  assert.equal(f.inventory.auditLedger.structuralDecisions[0].currentState,'unknown');
  assert.equal(f.inventory.counts.reviewedItems,1);
  f.evidence[evidenceFile][4].rationale='Changed evidence';apply(f);
  assert.equal(f.inventory.auditLedger.structuralDecisions[0].historicalEvidence,'unknown');
});

test('English and Japanese flow review renews only inspected contexts and retains unknown history',async()=>{
  const root=fileURLToPath(new URL('../',import.meta.url)),inventory=await historicalReviewInventory(root);
  await module.loadCopyLedger({root,inventory});
  const ledger=JSON.parse(await readFile(path.join(root,'docs/copy/copy-ledger.json'),'utf8'));
  const additions=ledger.catalogueReviews.filter(row=>row.evidence.file===enJaEvidenceFile);
  const revisions=ledger.catalogueRevisions.filter(row=>row.evidence.file===enJaEvidenceFile);
  assert.equal(hash(JSON.stringify(ledger.catalogueReviews.slice(0,220))),'41fbd52c5d6fb54f4f8feedc89d92104e97b5347dce0588d626de6ae6b5fc5b9','all inherited base records remain byte-identical when serialized');
  assert.equal(hash(JSON.stringify(ledger.catalogueRevisions.slice(0,172))),'a647e3b1c8b47a11f011350ee7db2c78ed57c8c32f3b1f5c1cf74be421718146','all inherited revision records remain byte-identical when serialized');
  assert.equal(additions.length,75,'only the newly inspected wording and illustrative-preview values enter the base ledger');
  assert.equal(revisions.length,81,'twenty unchanged four-locale contracts and one rewritten Japanese highlight failure receive linked re-reviews');
  const changed=revisions.filter(row=>!enJaContextKeys.includes(row.key));
  assert.deepEqual(changed.map(row=>[row.key,row.locale]),[['reader.highlight.saveFailed','ja']]);
  assert.deepEqual([...new Set(revisions.filter(row=>enJaContextKeys.includes(row.key)).map(row=>row.key))].sort(),[...enJaContextKeys].sort());
  for(const key of enJaContextKeys)assert.deepEqual(revisions.filter(row=>row.key===key).map(row=>row.locale).sort(),['en','ja','zh-Hans','zh-Hant']);
  const evidence=JSON.parse(await readFile(path.join(root,enJaEvidenceFile),'utf8'));
  assert.equal(evidence.length,156);
  const consent=evidence.find(row=>row.key==='daily.consent'&&row.locale==='ja');
  assert.deepEqual([consent.lintMaintenance.removedBinding.itemId,consent.lintMaintenance.removedBinding.locale,consent.lintMaintenance.removedBinding.rule,consent.lintMaintenance.removedBinding.match],['daily.consent','ja','prh','ホスト']);
  const debt=JSON.parse(await readFile(path.join(root,'tools/copy-lint-debt.json'),'utf8'));
  assert.ok(!debt.entries.some(row=>row.itemId==='daily.consent'&&row.locale==='ja'&&row.rule==='prh'),'the absent host-jargon alert must not retain a stale debt binding');
  for(const row of [...additions,...revisions]){
    const record=evidence[row.evidence.index],item=inventory.items.find(item=>item.id===row.key);
    assert.equal(record.reviewedBy,'agent');assert.equal(record.humanReviewed,false);
    assert.ok(Array.isArray(record.inspectedFiles)&&record.inspectedFiles.length>0,'every entry identifies the actual inspected owner');
    assert.equal(item.localeReviews[row.locale].state,'reviewed');
    if(row.supersedesSha256){
      const previous=[...ledger.catalogueReviews,...ledger.catalogueRevisions].find(candidate=>hash(JSON.stringify(candidate))===row.supersedesSha256);
      assert.ok(previous,'the exact preceding record remains in immutable history');
      assert.equal(previous.key,row.key);assert.equal(previous.locale,row.locale);
      if(enJaContextKeys.includes(row.key))assert.equal(previous.valueSha256,row.valueSha256,'context-only renewals retain their original wording');
    }
  }
  const allEvidence={};for(const file of new Set([...ledger.catalogueReviews,...ledger.catalogueRevisions,...ledger.structuralDecisions].map(row=>row.evidence.file)))allEvidence[file]=JSON.parse(await readFile(path.join(root,file),'utf8'));
  // Removing this supplement's base pairs also removes their later revisions;
  // an artificial missing-predecessor chain is not prior historical uncertainty.
  const removedPairs=new Set(additions.map(row=>JSON.stringify([row.key,row.locale])));
  const prior=module.applyCopyLedger({inventory:structuredClone(inventory),ledger:{...ledger,catalogueReviews:ledger.catalogueReviews.filter(row=>row.evidence.file!==enJaEvidenceFile),catalogueRevisions:ledger.catalogueRevisions.filter(row=>row.evidence.file!==enJaEvidenceFile&&!removedPairs.has(JSON.stringify([row.key,row.locale])))},evidence:allEvidence});
  const renewed=new Set([...enJaContextKeys,'reader.highlight.saveFailed']);
  assert.deepEqual(inventory.auditLedger.reopened.filter(row=>!renewed.has(row.key)),prior.auditLedger.reopened.filter(row=>!renewed.has(row.key)),'uninspected historical uncertainty cannot disappear through this supplement');
});

test('public identity context renewals preserve all predecessor records and the sixty existing unknown decisions',async()=>{
 const root=fileURLToPath(new URL('../',import.meta.url)),inventory=await historicalReviewInventory(root);await module.loadCopyLedger({root,inventory});
 const ledger=JSON.parse(await readFile(path.join(root,'docs/copy/copy-ledger.json'),'utf8')),revisions=ledger.catalogueRevisions.filter(row=>row.evidence.file===publicIdentityEvidenceFile),evidence={};
 for(const file of new Set([...ledger.catalogueReviews,...ledger.catalogueRevisions,...ledger.structuralDecisions].map(row=>row.evidence.file)))evidence[file]=JSON.parse(await readFile(path.join(root,file),'utf8'));
 const inheritedBase=ledger.catalogueReviews.filter(row=>!get486EvidenceFiles.includes(row.evidence.file));
 assert.equal(inheritedBase.length,295,'the public-identity context-only renewal did not admit new wording');assert.equal(hash(JSON.stringify(inheritedBase)),'d64f6a0bfaac0a3c704c5a0d49d5d8bd4cdd865f64608ca72b17f6fea3a73f2a');
 assert.equal(hash(JSON.stringify(ledger.catalogueRevisions.slice(0,253))),'0b1ebc491703c96ce43f07d9a07543ab60fd498892804a3dbbeb9c81c6a6b888','all predecessor revisions retain their exact serialized bytes');
 assert.equal(hash(JSON.stringify(ledger.structuralDecisions)),'201913f80a9fd2276d3ddd4c8c37813a7f498d82284726ed3383c13be89d74b2','structural evidence remains historical');
 const allLocaleKeys=['prefs.help','memory.noBook','sc.mod','portal.upload.choose','portal.upload.explanation','portal.upload.intro','portal.upload.retry','portal.upload.storing','prefs.typeface.kai','reader.settings.details','prefs.saveFailed','daily.status.saveFailed'];
 const japaneseKeys=['chat.settings','cm','manual.saved','daily.binding.book','daily.consent','daily.field.book','daily.pause','daily.resume','daily.status.consentRequired','daily.status.error','daily.permission.title','daily.permission.description','daily.pause.toggle'];
 const expected=allLocaleKeys.flatMap(key=>locales.map(locale=>JSON.stringify([key,locale]))).concat(japaneseKeys.map(key=>JSON.stringify([key,'ja']))).sort();
 assert.equal(revisions.length,61);assert.equal(evidence[publicIdentityEvidenceFile].length,61);assert.deepEqual(revisions.map(row=>JSON.stringify([row.key,row.locale])).sort(),expected);
 const inputs=new Map(inventory.source.inputs.map(row=>[row.file,row.sha256]));
 for(const row of revisions){
  const previous=[...ledger.catalogueReviews,...ledger.catalogueRevisions].find(previous=>hash(JSON.stringify(previous))===row.supersedesSha256),record=evidence[publicIdentityEvidenceFile][row.evidence.index],item=inventory.items.find(item=>item.id===row.key);
  assert.ok(previous);assert.equal(previous.key,row.key);assert.equal(previous.locale,row.locale);assert.equal(previous.valueSha256,row.valueSha256);assert.equal(record.before,record.after);assert.equal(row.review.decision,'preserve');assert.equal(item.localeReviews[row.locale].state,'reviewed');assert.equal(record.reviewedBy,'agent');assert.equal(record.humanReviewed,false);
  assert.equal(record.contextChange.predecessorSha256,row.supersedesSha256);assert.deepEqual(record.contextChange.currentConsumers,item.consumers);assert.ok(record.contextChange.changedFiles.length>0);
  for(const changed of record.contextChange.changedFiles){assert.ok(record.inspectedFiles.includes(changed.file));assert.equal(changed.afterSha256,row.context.files.find(file=>file.file===changed.file).sha256);if(item.localeReviews[row.locale].evidence.recordSha256===row.evidence.recordSha256)assert.equal(changed.afterSha256,inputs.get(changed.file));assert.notEqual(changed.beforeSha256,changed.afterSha256);}
  if(['daily.pause','daily.resume'].includes(row.key)){assert.equal(row.review.exposure,previous.review.exposure);assert.match(record.exposure,/current exposure unknown/);assert.deepEqual(item.consumers,[]);}
 }
 // Removing a historical supplement must also remove its dependent revisions.
 // Production validation still rejects any genuinely missing predecessor.
 const removed=new Set(ledger.catalogueRevisions.filter(row=>row.evidence.file===publicIdentityEvidenceFile).map(row=>hash(JSON.stringify(row))));
 const retained=ledger.catalogueRevisions.filter(row=>{if(removed.has(hash(JSON.stringify(row)))||removed.has(row.supersedesSha256)){removed.add(hash(JSON.stringify(row)));return false;}return true;});
 const before=module.applyCopyLedger({inventory:structuredClone(inventory),ledger:{...ledger,catalogueRevisions:retained},evidence}),renewed=new Set(expected);
 assert.equal(before.auditLedger.reopened.length,121);assert.equal(inventory.auditLedger.reopened.length,60);
 assert.deepEqual(inventory.auditLedger.reopened,before.auditLedger.reopened.filter(row=>!renewed.has(JSON.stringify([row.key,row.locale]))),'all previously unknown key/locale decisions remain unknown without re-review');
});

test('GET-486 adds exact consent, queue and language-context reviews while retaining all history and sixty unknown decisions',async()=>{
 const root=fileURLToPath(new URL('../',import.meta.url)),inventory=await historicalReviewInventory(root);await module.loadCopyLedger({root,inventory});
 const ledger=JSON.parse(await readFile(path.join(root,'docs/copy/copy-ledger.json'),'utf8')),evidence={};
 for(const file of new Set([...ledger.catalogueReviews,...ledger.catalogueRevisions,...ledger.structuralDecisions].map(row=>row.evidence.file)))evidence[file]=JSON.parse(await readFile(path.join(root,file),'utf8'));
 const supplementFiles=new Set(get486EvidenceFiles),additions=ledger.catalogueReviews.filter(row=>supplementFiles.has(row.evidence.file)),revisions=ledger.catalogueRevisions.filter(row=>supplementFiles.has(row.evidence.file)),records=[...supplementFiles].flatMap(file=>evidence[file]);
 assert.equal(hash(JSON.stringify(ledger.catalogueReviews.slice(0,295))),'d64f6a0bfaac0a3c704c5a0d49d5d8bd4cdd865f64608ca72b17f6fea3a73f2a','every inherited base record retains its exact serialized bytes');
 assert.equal(hash(JSON.stringify(ledger.catalogueReviews.slice(0,307))),'acc33b2a3b1a3b93582655e5a02179b4027d91f2ac2939a5882868da01e0eb83','continued-audio feedback appends its four values after the preceding base records');
 assert.equal(hash(JSON.stringify(ledger.catalogueRevisions.slice(0,314))),'f3e00b58a2316e39d912a9bf15a96e7de7f19e408c16be76f0a703ec06692dd4','every inherited revision retains its exact serialized bytes');
 assert.equal(hash(JSON.stringify(ledger.catalogueRevisions.slice(0,345))),'376a6d1e17cffc8f5242ee1857a764bf93a0348de9254c4d6e6d5d55f7f979fe','the final language renewal also retains all preceding GET-486 records');
 assert.equal(hash(JSON.stringify(ledger.catalogueRevisions.slice(0,377))),'200a47902678213d23b18603dd19da8f0d5c290e849a733ec3775a3c1eec4c17','the final consent-revision renewal retains the complete language-review history');
 assert.equal(hash(JSON.stringify(ledger.catalogueRevisions.slice(0,392))),'bed58509131b27be011f1b4d182e35bb2bd3be831d711aec8c22077f487e5529','continued-audio feedback retains every preceding consent and language revision');
 assert.equal(hash(JSON.stringify(ledger.catalogueRevisions.slice(0,404))),'eea3d856d6f771f6c551103b4ad16e590ba5e59ee6d92115a67550cf2c2b0cc4','guide-language recovery retains the complete preceding audio history');
 assert.equal(hash(JSON.stringify(ledger.catalogueRevisions.slice(0,412))),'040687765d3269113627fa49ea13c4c31555dbaa3799624467d346b8fb861943','the legacy-cache missing-row guard retains all preceding guide-language reviews');
 assert.equal(hash(JSON.stringify(ledger.structuralDecisions)),'201913f80a9fd2276d3ddd4c8c37813a7f498d82284726ed3383c13be89d74b2','all structural evidence remains historical');
 const pairs=rows=>rows.map(row=>JSON.stringify([row.key,row.locale])).sort(),newPairs=[...webConsentAudioNewKeys,'audio.nextPreparationFailed'].flatMap(key=>locales.map(locale=>({key,locale}))),renewedPairs=[...webConsentAudioRenewalKeys,...webConsentImportKeys,...sourceLanguageRenewalKeys,'guide.consentRequired','guide.allowAndPrepare',...webConsentAudioRenewalKeys,'audio.queued','guide.consentRequired','guide.allowAndPrepare','guide.consentRequired','guide.allowAndPrepare'].flatMap(key=>locales.map(locale=>({key,locale}))).concat(webConsentCompanionKeys.flatMap(key=>[{key,locale:'ja'},{key,locale:'ja'}]));
 assert.equal(additions.length,16);assert.equal(revisions.length,106);assert.equal(evidence[webConsentAudioEvidenceFile].length,43);assert.equal(evidence[sourceLanguageEvidenceFile].length,32);assert.equal(evidence[consentRevisionEvidenceFile].length,15);assert.equal(evidence[audioContinuationEvidenceFile].length,16);assert.equal(evidence[guideLanguageEvidenceFile].length,8);assert.equal(evidence[guideLegacyCacheEvidenceFile].length,8);assert.equal(records.length,122);
 assert.deepEqual(pairs(additions),pairs(newPairs));assert.deepEqual(pairs(revisions),pairs(renewedPairs));
 assert.equal(ledger.catalogueReviews.length,295+additions.length);assert.equal(ledger.catalogueRevisions.filter(row=>row.evidence.file!=='docs/verification/2026-11-11-get-488-consent-modal/copy-decisions.json').length,314+revisions.length+16+16+16,'source-narration, paused-resume and ready-clip each append sixteen separately bound revisions; the six consent-modal revisions remain independent');
 const inputs=new Map(inventory.source.inputs.map(row=>[row.file,row.sha256]));
 for(const row of [...additions,...revisions]){
  const record=evidence[row.evidence.file][row.evidence.index],item=inventory.items.find(item=>item.id===row.key),historical=inventory.auditLedger.superseded.find(old=>old.recordSha256===hash(JSON.stringify(row)));
  assert.equal(row.review.by,'agent');assert.equal(row.review.decision,'preserve');assert.equal(record.reviewedBy,'agent');assert.equal(record.humanReviewed,false);assert.equal(item.localeReviews[row.locale].state,'reviewed');
  assert.equal(record.after,item.values[row.locale].value);assert.equal(record.localeCheck.length>0,true);assert.ok(record.sourceFacts.length>0);
  assert.deepEqual(record.inspectedFiles,row.context.files.map(file=>file.file));
  if(historical)assert.equal(historical.historicalEvidence,'verified','only a verified exact predecessor may carry an older source digest');
  else {assert.equal(row.context.consumersSha256,hash(JSON.stringify(item.consumers)));for(const file of row.context.files)assert.equal(file.sha256,inputs.get(file.file));}
  if(row.evidence.file===sourceLanguageEvidenceFile){assert.deepEqual(record.contextChange.changedFiles.map(file=>file.file),['server/library-service.mjs']);assert.ok(row.context.files.some(file=>file.file==='app/source-language.mjs'));assert.ok(row.context.files.some(file=>file.file==='app/book-reading-languages.mjs'));}
  if(row.evidence.file===consentRevisionEvidenceFile){assert.deepEqual(record.contextChange.changedFiles.map(file=>file.file),row.key.startsWith('guide.')?['app/reader-conversation.mjs','app/reader-reading-guide.mjs']:['app/reader-conversation.mjs']);}
  if(row.evidence.file===audioContinuationEvidenceFile){const followup=ledger.catalogueRevisions.find(next=>next.evidence.file===sourceNarrationEvidenceFile&&next.supersedesSha256===hash(JSON.stringify(row)));assert.ok(followup,'only the precise source-narration successor can supersede this audio evidence');assert.equal(historical.replacedBy.recordSha256,hash(JSON.stringify(followup)));if(row.supersedesSha256)assert.deepEqual(record.contextChange.changedFiles.map(file=>file.file),['app/reader-audio.js']);}
  if(row.evidence.file===guideLanguageEvidenceFile)assert.deepEqual(record.contextChange.changedFiles.map(file=>file.file),['app/reader-reading-guide.mjs','server/reading-guide.mjs']);
  if(row.evidence.file===guideLegacyCacheEvidenceFile){assert.equal(historical,undefined);assert.deepEqual(record.contextChange.changedFiles.map(file=>file.file),['app/reader-reading-guide.mjs']);}
  if([guideLanguageEvidenceFile,guideLegacyCacheEvidenceFile].includes(row.evidence.file)){assert.deepEqual(record.inspectedDependencyFiles.map(file=>file.file),['harness/reading-guide-generator.mjs','packages/contracts/reading-guide-context.mjs']);for(const file of record.inspectedDependencyFiles)assert.equal(file.sha256,hash(await readFile(path.join(root,file.file))),'generator and shared language-check bytes are independently bound outside the copy scan');}
  if(row.supersedesSha256){
   const previous=[...ledger.catalogueReviews,...ledger.catalogueRevisions].find(candidate=>hash(JSON.stringify(candidate))===row.supersedesSha256);
   assert.ok(previous);assert.equal(previous.key,row.key);assert.equal(previous.locale,row.locale);assert.equal(previous.valueSha256,row.valueSha256);assert.equal(record.before,record.after);assert.equal(record.contextChange.predecessorSha256,row.supersedesSha256);
   assert.equal(hash(JSON.stringify(record.contextChange.currentConsumers)),row.context.consumersSha256,'historical consumer locations bind their own preserved context; effective records also bind current locations above');assert.ok(record.contextChange.changedFiles.length>0);assert.equal(row.review.exposure,previous.review.exposure);
   for(const changed of record.contextChange.changedFiles){assert.ok(record.inspectedFiles.includes(changed.file));assert.equal(changed.beforeSha256,previous.context.files.find(file=>file.file===changed.file).sha256);assert.equal(changed.afterSha256,row.context.files.find(file=>file.file===changed.file).sha256);assert.notEqual(changed.beforeSha256,changed.afterSha256);}
  }else assert.equal(record.before,null,'new catalogue values cannot claim a fabricated predecessor');
 }
 const before=module.applyCopyLedger({inventory:structuredClone(inventory),ledger:{...ledger,catalogueReviews:ledger.catalogueReviews.filter(row=>!supplementFiles.has(row.evidence.file)),catalogueRevisions:ledger.catalogueRevisions.filter(row=>!supplementFiles.has(row.evidence.file)&&row.evidence.file!==sourceNarrationEvidenceFile&&row.evidence.file!==pausedResumeEvidenceFile&&row.evidence.file!==readyClipEvidenceFile)},evidence}),renewed=new Set(pairs(revisions));
 assert.equal(before.auditLedger.reopened.length,99);assert.equal(inventory.auditLedger.reopened.length,60);
 assert.deepEqual(inventory.auditLedger.reopened,before.auditLedger.reopened.filter(row=>!renewed.has(JSON.stringify([row.key,row.locale]))),'no uninspected historical unknown can disappear');
 const addedPairs=new Set(pairs(additions)),renewedExisting=[...renewed].filter(pair=>!addedPairs.has(pair));
 assert.equal(inventory.counts.reviewedLocaleValues,before.counts.reviewedLocaleValues+additions.length+renewedExisting.length,'a repeated exact-context renewal counts its key/locale only once, including new keys renewed later');
 assert.equal(inventory.auditLedger.humanReviewed,false);assert.ok(inventory.auditLedger.structuralDecisions.every(row=>row.currentState==='unknown'));
});

test('source-narration followup renews exactly sixteen drifted locale bindings and leaves the original sixty unknown',async()=>{
 const root=fileURLToPath(new URL('../',import.meta.url)),inventory=await historicalReviewInventory(root);await module.loadCopyLedger({root,inventory});
 const ledger=JSON.parse(await readFile(path.join(root,'docs/copy/copy-ledger.json'),'utf8')),evidence={};for(const file of new Set([...ledger.catalogueReviews,...ledger.catalogueRevisions,...ledger.structuralDecisions].map(row=>row.evidence.file)))evidence[file]=JSON.parse(await readFile(path.join(root,file),'utf8'));
 const parent=ledger.catalogueRevisions.filter(row=>row.evidence.file!==sourceNarrationEvidenceFile&&row.evidence.file!==pausedResumeEvidenceFile&&row.evidence.file!==readyClipEvidenceFile),revisions=ledger.catalogueRevisions.filter(row=>row.evidence.file===sourceNarrationEvidenceFile),pairs=rows=>rows.map(row=>JSON.stringify([row.key,row.locale])).sort(),expected=sourceNarrationRenewalKeys.flatMap(key=>locales.map(locale=>({key,locale}))),inputs=new Map(inventory.source.inputs.map(file=>[file.file,file.sha256]));
 assert.equal(hash(JSON.stringify(ledger.catalogueReviews)),'bb9aa21dce94d0cabe9f962bd7fe76088530e3bae96804c9b8291c01f5bf53ad','all 311 inherited base decisions remain exactly serialized');
 assert.equal(hash(JSON.stringify(ledger.catalogueRevisions.slice(0,420))),'c3ab29e73f7f592f57c1258c65be3595c226ecacff99e9c7c5088fdba07b2ccc','the complete parent 420-revision history is immutable');
 assert.equal(ledger.catalogueRevisions.length,474);assert.equal(parent.length,426);
 assert.equal(hash(JSON.stringify(ledger.catalogueRevisions.slice(420,426))),'f160ba77c9914ecb313de134bab87ae32e325e3841fa5f62ecac806258c34429','all six merged consent-modal revisions retain their exact original records');
 assert.equal(hash(JSON.stringify(ledger.catalogueRevisions.slice(426,442))),'832a1d65b352a333109a8e303e6645b56660417b928a56c289cabd2b44abe89a','all sixteen independent source-narration revisions retain their exact original records');
 assert.equal(ledger.catalogueReviews.length,311);assert.equal(revisions.length,16);assert.equal(evidence[sourceNarrationEvidenceFile].length,16);assert.deepEqual(pairs(revisions),pairs(expected));assert.deepEqual(pairs(evidence[sourceNarrationEvidenceFile]),pairs(expected));
 for(const [index,row]of revisions.entries()){
  const previous=[...ledger.catalogueReviews,...parent].find(old=>hash(JSON.stringify(old))===row.supersedesSha256),record=evidence[sourceNarrationEvidenceFile][index],item=inventory.items.find(item=>item.id===row.key);assert.ok(previous);assert.equal(previous.evidence.file,audioContinuationEvidenceFile);assert.equal(previous.key,row.key);assert.equal(previous.locale,row.locale);assert.equal(previous.valueSha256,row.valueSha256);
  assert.equal(row.evidence.file,sourceNarrationEvidenceFile);assert.equal(row.evidence.index,index);assert.equal(row.evidence.recordSha256,hash(JSON.stringify(record)));assert.equal(record.key,row.key);assert.equal(record.locale,row.locale);assert.equal(record.file,row.file);assert.equal(record.before,record.after);assert.equal(record.after,item.values[row.locale].value);
  assert.equal(row.review.by,'agent');assert.equal(row.review.decision,'preserve');assert.equal(record.reviewedBy,'agent');assert.equal(record.humanReviewed,false);assert.equal(row.review.exposure,previous.review.exposure,'context-only renewal cannot upgrade prior static-discovery or acceptance claims');assert.ok(record.localeCheck.length>20);assert.ok(record.sourceFacts.length>=4);
  const followup=ledger.catalogueRevisions.find(next=>next.evidence.file===pausedResumeEvidenceFile&&next.supersedesSha256===hash(JSON.stringify(row))),historical=inventory.auditLedger.superseded.find(old=>old.recordSha256===hash(JSON.stringify(row)));assert.ok(followup,'only the exact paused-resume successor may renew this preserved review');assert.equal(historical.historicalEvidence,'verified');assert.equal(historical.replacedBy.recordSha256,hash(JSON.stringify(followup)));
  assert.equal(item.localeReviews[row.locale].state,'reviewed');assert.deepEqual(record.inspectedFiles,row.context.files.map(file=>file.file));for(const file of row.context.files){const change=evidence[pausedResumeEvidenceFile][followup.evidence.index].contextChange.changedFiles.find(change=>change.file===file.file);assert.equal(file.sha256,change?change.beforeSha256:inputs.get(file.file),'superseded source bytes remain bound to their exact successor; unaffected context still binds physical bytes');}
  assert.equal(record.contextChange.predecessorSha256,row.supersedesSha256);assert.equal(record.contextChange.predecessorConsumersSha256,previous.context.consumersSha256);assert.deepEqual(record.contextChange.currentConsumers,item.consumers);assert.deepEqual(item.consumers,[],'the agent inspection does not pretend to repair unresolved static discovery');assert.equal(row.context.consumersSha256,hash(JSON.stringify(item.consumers)));
  assert.deepEqual(record.contextChange.changedFiles,[{file:'app/reader-audio.js',beforeSha256:previous.context.files.find(file=>file.file==='app/reader-audio.js').sha256,afterSha256:row.context.files.find(file=>file.file==='app/reader-audio.js').sha256}]);assert.notEqual(record.contextChange.changedFiles[0].beforeSha256,record.contextChange.changedFiles[0].afterSha256);
  assert.deepEqual(record.contextChange.addedFiles,['app/reader-audio-bootstrap.mjs','app/reader-audio-metadata.mjs'].map(file=>({file,sha256:inputs.get(file)})));for(const added of record.contextChange.addedFiles)assert.ok(!previous.context.files.some(file=>file.file===added.file),'newly inspected dependencies have no fabricated predecessor digest');
  assert.deepEqual(row.context.files.filter(file=>!['app/reader-audio.js','app/reader-audio-bootstrap.mjs','app/reader-audio-metadata.mjs'].includes(file.file)),previous.context.files.filter(file=>file.file!=='app/reader-audio.js'),'all other inherited source bindings retain their exact hashes');
 }
 const before=module.applyCopyLedger({inventory:structuredClone(inventory),ledger:{...ledger,catalogueRevisions:parent},evidence}),renewed=new Set(pairs(revisions));assert.equal(before.auditLedger.reopened.length,76);assert.equal(inventory.auditLedger.reopened.length,60);assert.equal(inventory.counts.reviewedLocaleValues,before.counts.reviewedLocaleValues+16);
 assert.deepEqual(inventory.auditLedger.reopened,before.auditLedger.reopened.filter(row=>!renewed.has(JSON.stringify([row.key,row.locale]))),'the same sixty unresolved historical decisions, including their reasons, remain unknown');
 const empty=inventory.items.find(item=>item.id==='audio.empty');for(const locale of locales)assert.equal(empty.localeReviews[locale].state,'unknown','saved-list emptiness is outside this source-selection supplement');assert.equal(inventory.counts.reviewedLocaleValues,251);assert.equal(inventory.auditLedger.humanReviewed,false);assert.equal(inventory.auditLedger.structuralDecisions.length,19);assert.ok(inventory.auditLedger.structuralDecisions.every(row=>row.currentState==='unknown'));
});

test('paused-resume review appends sixteen exact successors without changing wording, history or unknown debt',async()=>{
 const root=fileURLToPath(new URL('../',import.meta.url)),inventory=await historicalReviewInventory(root);await module.loadCopyLedger({root,inventory});
 const ledger=JSON.parse(await readFile(path.join(root,'docs/copy/copy-ledger.json'),'utf8')),evidence={};for(const file of new Set([...ledger.catalogueReviews,...ledger.catalogueRevisions,...ledger.structuralDecisions].map(row=>row.evidence.file)))evidence[file]=JSON.parse(await readFile(path.join(root,file),'utf8'));
 const parent=ledger.catalogueRevisions.slice(0,442),revisions=ledger.catalogueRevisions.filter(row=>row.evidence.file===pausedResumeEvidenceFile),records=evidence[pausedResumeEvidenceFile],inputs=new Map(inventory.source.inputs.map(file=>[file.file,file.sha256])),pairs=rows=>rows.map(row=>JSON.stringify([row.key,row.locale])).sort(),expected=sourceNarrationRenewalKeys.flatMap(key=>locales.map(locale=>({key,locale})));
 assert.equal(ledger.catalogueReviews.length,311);assert.equal(ledger.catalogueRevisions.length,474);assert.equal(revisions.length,16);assert.equal(records.length,16);
 assert.equal(hash(JSON.stringify(ledger.catalogueReviews)),'bb9aa21dce94d0cabe9f962bd7fe76088530e3bae96804c9b8291c01f5bf53ad','all 311 base records retain exact serialized bytes');
 assert.equal(hash(JSON.stringify(parent)),'e15db484861a960791cfbac171494a6ae8fad07a7ed633583aa9bb8f165aae4b','the complete 442-revision prefix, including GET-488 and source narration, remains immutable');
 assert.equal(hash(JSON.stringify(ledger.structuralDecisions)),'201913f80a9fd2276d3ddd4c8c37813a7f498d82284726ed3383c13be89d74b2','no structural history is rewritten');
 assert.deepEqual(pairs(revisions),pairs(expected));assert.deepEqual(pairs(records),pairs(expected));
 for(const [index,row]of revisions.entries()){
  const previous=parent.find(old=>hash(JSON.stringify(old))===row.supersedesSha256),record=records[index],item=inventory.items.find(item=>item.id===row.key);assert.ok(previous);assert.equal(previous.evidence.file,sourceNarrationEvidenceFile);assert.equal(previous.key,row.key);assert.equal(previous.locale,row.locale);assert.equal(previous.valueSha256,row.valueSha256);
  assert.equal(ledger.catalogueRevisions.filter(next=>next.supersedesSha256===row.supersedesSha256).length,1,'the exact predecessor has one successor and no fork');
  assert.deepEqual(row.evidence,{file:pausedResumeEvidenceFile,index,recordSha256:hash(JSON.stringify(record))});assert.equal(record.key,row.key);assert.equal(record.locale,row.locale);assert.equal(record.file,row.file);assert.equal(record.before,record.after);assert.equal(record.after,item.values[row.locale].value);assert.equal(hash(record.after),row.valueSha256);
  assert.equal(row.review.by,'agent');assert.equal(row.review.decision,'preserve');assert.equal(record.reviewedBy,'agent');assert.equal(record.humanReviewed,false);assert.equal(record.copyProgram,'GET-202');assert.equal(record.implementationIssue,'GET-486');assert.equal(row.review.exposure,previous.review.exposure,'a source renewal cannot upgrade static discovery or live acceptance');assert.ok(record.localeCheck.length>20);assert.ok(record.sourceFacts.length>=7);
  const followup=ledger.catalogueRevisions.find(next=>next.evidence.file===readyClipEvidenceFile&&next.supersedesSha256===hash(JSON.stringify(row))),historical=inventory.auditLedger.superseded.find(old=>old.recordSha256===hash(JSON.stringify(row)));assert.ok(followup,'only the exact ready-clip successor may renew this preserved review');assert.equal(historical.historicalEvidence,'verified');assert.equal(historical.replacedBy.recordSha256,hash(JSON.stringify(followup)));
  assert.equal(item.localeReviews[row.locale].state,'reviewed');assert.equal(item.localeReviews[row.locale].evidence.file,readyClipEvidenceFile);assert.deepEqual(record.inspectedFiles,row.context.files.map(file=>file.file));assert.deepEqual(row.context.files.map(file=>file.file),previous.context.files.map(file=>file.file));for(const file of row.context.files){const change=evidence[readyClipEvidenceFile][followup.evidence.index].contextChange.changedFiles.find(change=>change.file===file.file);assert.equal(file.sha256,change?change.beforeSha256:inputs.get(file.file),'superseded source bytes bind their exact successor; unaffected context still binds physical bytes');}
  assert.deepEqual(record.contextChange,{predecessorSha256:row.supersedesSha256,predecessorConsumersSha256:previous.context.consumersSha256,currentConsumers:item.consumers,changedFiles:['app/book-audio-playback.mjs','app/reader-audio.js'].map(file=>({file,beforeSha256:previous.context.files.find(row=>row.file===file).sha256,afterSha256:row.context.files.find(row=>row.file===file).sha256})),addedFiles:[]});for(const changed of record.contextChange.changedFiles)assert.notEqual(changed.beforeSha256,changed.afterSha256);
  assert.deepEqual(item.consumers,[],'dynamic consumer discovery is still unresolved');assert.equal(row.context.consumersSha256,hash(JSON.stringify(item.consumers)));assert.equal(row.context.consumersSha256,previous.context.consumersSha256);
  assert.deepEqual(row.context.files.filter(file=>!['app/book-audio-playback.mjs','app/reader-audio.js'].includes(file.file)),previous.context.files.filter(file=>!['app/book-audio-playback.mjs','app/reader-audio.js'].includes(file.file)),'all unrelated source bindings retain exact hashes');
 }
 const before=module.applyCopyLedger({inventory:structuredClone(inventory),ledger:{...ledger,catalogueRevisions:parent},evidence}),renewed=new Set(pairs(revisions));assert.equal(before.auditLedger.reopened.length,76);assert.equal(inventory.auditLedger.reopened.length,60);assert.deepEqual(inventory.auditLedger.reopened,before.auditLedger.reopened.filter(row=>!renewed.has(JSON.stringify([row.key,row.locale]))),'every original unknown and reason is preserved');
 assert.equal(inventory.counts.reviewedLocaleValues,before.counts.reviewedLocaleValues+16);assert.equal(inventory.counts.reviewedLocaleValues,251);assert.equal(inventory.counts.reviewedItems,45);assert.equal(inventory.auditLedger.humanReviewed,false);assert.equal(inventory.auditLedger.structuralDecisions.length,19);assert.ok(inventory.auditLedger.structuralDecisions.every(row=>row.currentState==='unknown'));
});

test('the ledger retains GET-218 evidence and binds the first-use review with dynamic denominators',async()=>{
  const root=fileURLToPath(new URL('../',import.meta.url));
  const inventory=await historicalReviewInventory(root);
  await module.loadCopyLedger({root,inventory});
  const ledger=JSON.parse(await readFile(path.join(root,'docs/copy/copy-ledger.json'),'utf8'));
  const historical=ledger.catalogueReviews.filter(row=>row.evidence.file==='docs/verification/get-218/copy-decisions.json');
  const firstUse=ledger.catalogueReviews.filter(row=>row.evidence.file==='docs/verification/get-202-first-use/copy-decisions.json');
  const chatScope=ledger.catalogueReviews.filter(row=>row.evidence.file==='docs/verification/get-202-chat-scope/copy-decisions.json');
  const preferenceRecovery=ledger.catalogueReviews.filter(row=>row.evidence.file==='docs/verification/get-202-preference-recovery/copy-decisions.json');
  const upload=ledger.catalogueReviews.filter(row=>row.evidence.file==='docs/verification/2026-11-10-get-202-upload-copy/copy-decisions.json');
  const typography=ledger.catalogueReviews.filter(row=>row.evidence.file==='docs/verification/2026-11-10-get-202-reader-settings-copy/copy-decisions.json');
  const saveFeedback=ledger.catalogueReviews.filter(row=>row.evidence.file==='docs/verification/2026-11-10-get-202-settings-save-copy/copy-decisions.json');
  const helpRevisions=ledger.catalogueRevisions.filter(row=>row.evidence.file==='docs/verification/2026-11-10-get-202-settings-save-copy/copy-decisions.json');
  const readerResult=ledger.catalogueReviews.filter(row=>row.evidence.file==='docs/verification/2026-11-10-get-202-reader-result-feedback/copy-decisions.json');
  const outcomeRevisions=ledger.catalogueRevisions.filter(row=>row.evidence.file==='docs/verification/2026-11-10-get-202-reader-result-feedback/copy-decisions.json');
  const nonreaderSave=ledger.catalogueReviews.filter(row=>row.evidence.file==='docs/verification/2026-11-10-get-202-nonreader-save-feedback/copy-decisions.json');
  const readerRecovery=ledger.catalogueReviews.filter(row=>row.evidence.file==='docs/verification/2026-11-10-get-202-reader-recovery-wording/copy-decisions.json');
  const bookAudioEvidence='docs/verification/2026-11-10-book-audio-copy/copy-decisions.json';
  const bookAudio=ledger.catalogueReviews.filter(row=>row.evidence.file===bookAudioEvidence);
  const bookAudioRevisions=ledger.catalogueRevisions.filter(row=>row.evidence.file===bookAudioEvidence);
  const privacyEvidence='docs/verification/2026-11-10-privacy-web/copy-decisions.json';
  const privacyRevisions=ledger.catalogueRevisions.filter(row=>row.evidence.file===privacyEvidence);
  assert.equal(privacyRevisions.length,80,'20 inspected unchanged keys renew only their revised privacy source context');
  const homeEvidence='docs/verification/2026-11-10-home-listening/copy-decisions.json';
  const homeRevisions=ledger.catalogueRevisions.filter(row=>row.evidence.file===homeEvidence);
  const enJaReviews=ledger.catalogueReviews.filter(row=>row.evidence.file===enJaEvidenceFile);
  const webConsentAudioReviews=ledger.catalogueReviews.filter(row=>get486EvidenceFiles.includes(row.evidence.file));
  const homeRenewalKeys=['portal.upload.choose','portal.upload.explanation','portal.upload.intro','portal.upload.retry','portal.upload.storing','reader.b1.importUnconfirmed','reader.b1.importRefreshFailed','reader.b1.imported','reader.b1.importFailed','audio.autoPrepareFirstChapter','audio.autoPrepareFirstChapterPolicy'];
  assert.equal(homeRevisions.length,44,'only eleven unchanged UI contracts receive an inspected context renewal');
  assert.deepEqual([...new Set(homeRevisions.map(row=>row.key))].sort(),[...homeRenewalKeys].sort());
  for(const row of homeRevisions){
    const previous=[...ledger.catalogueReviews,...ledger.catalogueRevisions].find(candidate=>hash(JSON.stringify(candidate))===row.supersedesSha256);
    assert.ok(previous);assert.equal(previous.key,row.key);assert.equal(previous.locale,row.locale);
    assert.equal(previous.valueSha256,row.valueSha256,'homepage context renewal cannot change private UI wording');
    assert.equal(row.review.by,'agent');assert.equal(row.review.decision,'preserve');
    assert.equal(inventory.items.find(item=>item.id===row.key).localeReviews[row.locale].state,'reviewed');
  }
  assert.equal(historical.length,92,'original reviewed evidence is retained');
  assert.equal(new Set(historical.map(row=>row.key)).size,23);
  assert.equal(firstUse.length,20,'all five first-use labels have four locale decisions');
  assert.equal(chatScope.length,4,'the corrected chat disclosure is independently bound in every locale');
  assert.equal(preferenceRecovery.length,16,'four recovery labels have individually bound decisions in every locale');
  assert.equal(upload.length,20,'five visible upload labels have individually bound decisions in every locale');
  assert.equal(ledger.catalogueReviews.length,historical.length+firstUse.length+chatScope.length+preferenceRecovery.length+upload.length+typography.length+saveFeedback.length+readerResult.length+nonreaderSave.length+readerRecovery.length+bookAudio.length+enJaReviews.length+webConsentAudioReviews.length);
  assert.equal(readerRecovery.length,16,'four reader recovery keys have individually bound decisions in every locale');
  assert.deepEqual(readerRecovery.filter(row=>row.review.decision==='preserve').map(row=>[row.key,row.locale]),[['reader.shell.backupPending','en']],'accurate existing English action remains an explicit preserve decision');
  assert.equal(bookAudio.length,8,'two first-chapter consent labels have four individually attributed agent reviews');
  assert.equal(bookAudioRevisions.length,24,'exactly six existing import/translation keys renew their four-locale source bindings');
  const renewalKeys=['reader.b1.importUnconfirmed','reader.b1.importRefreshFailed','reader.b1.imported','reader.b1.importFailed','translation.savedNotice','translation.backgroundSaved'];
  assert.deepEqual([...new Set(bookAudioRevisions.map(row=>row.key))].sort(),[...renewalKeys].sort());
  const currentEvidence=JSON.parse(await readFile(path.join(root,bookAudioEvidence),'utf8'));
  assert.equal(currentEvidence.length,32);
  assert.ok(currentEvidence.every(row=>row.reviewedBy==='agent'&&row.humanReviewed===false));
  for(const key of [...renewalKeys,'audio.autoPrepareFirstChapter','audio.autoPrepareFirstChapterPolicy']){
    const rows=[...bookAudio,...bookAudioRevisions].filter(row=>row.key===key);
    assert.deepEqual(rows.map(row=>row.locale).sort(),['en','ja','zh-Hans','zh-Hant']);
    for(const row of rows){assert.equal(row.review.by,'agent');assert.equal(row.review.decision,'preserve');assert.equal(inventory.items.find(item=>item.id===key).localeReviews[row.locale].state,'reviewed');}
  }
  for(const row of bookAudio){
    for(const file of ['app/reader-audio.js','server/portal.mjs','server/book-audio-preferences.mjs','server/book-audio-imports.mjs','server/library-service.mjs'])assert.ok(row.context.files.some(entry=>entry.file===file),'consent binds its explicit choice, account storage and import admission');
  }
  const inheritedReviews=ledger.catalogueReviews.filter(row=>row.evidence.file!==bookAudioEvidence),inheritedRevisions=ledger.catalogueRevisions.filter(row=>row.evidence.file!==bookAudioEvidence&&row.evidence.file!==homeEvidence&&row.evidence.file!==privacyEvidence);
  for(const row of bookAudioRevisions){
    const previous=[...inheritedReviews,...inheritedRevisions].find(candidate=>hash(JSON.stringify(candidate))===row.supersedesSha256);
    assert.ok(previous,'each renewed review retains its exact historical predecessor');assert.equal(previous.key,row.key);assert.equal(previous.locale,row.locale);assert.equal(previous.valueSha256,row.valueSha256,'context renewal does not rewrite translated copy');
    assert.ok(row.context.files.some(file=>file.file==='app/reader.js'));assert.ok(row.context.files.some(file=>file.file==='server/library-service.mjs'));
  }
  const evidence={};for(const file of new Set([...ledger.catalogueReviews,...ledger.catalogueRevisions,...ledger.structuralDecisions].map(row=>row.evidence.file)))evidence[file]=JSON.parse(await readFile(path.join(root,file),'utf8'));
  const prior=module.applyCopyLedger({inventory:structuredClone(inventory),ledger:{...ledger,catalogueReviews:inheritedReviews,catalogueRevisions:inheritedRevisions},evidence});
  const contextRenewals=[...renewalKeys,...homeRenewalKeys,...privacyRevisions.map(row=>row.key),...enJaContextKeys,'reader.highlight.saveFailed'];
  assert.deepEqual(inventory.auditLedger.reopened.filter(row=>!contextRenewals.includes(row.key)),prior.auditLedger.reopened.filter(row=>!contextRenewals.includes(row.key)),'unrelated historical drift stays unresolved rather than receiving refreshed hashes');
  assert.equal(nonreaderSave.length,12,'three uncertain-save messages have independently bound decisions in every locale');
  const saveConsumers={'profile.saveFailed':'app/library-profile.mjs','daily.status.saveFailed':'app/library-daily-reading.mjs','observability.saveFailed':'app/observability-settings.mjs'};
  for(const [key,consumer] of Object.entries(saveConsumers)){
    const rows=nonreaderSave.filter(row=>row.key===key);assert.deepEqual(rows.map(row=>row.locale).sort(),['en','ja','zh-Hans','zh-Hant']);
    for(const row of rows){assert.equal(inventory.items.find(item=>item.id===key).localeReviews[row.locale].state,'reviewed');assert.ok(row.context.files.some(file=>file.file===consumer));if(key==='observability.saveFailed')assert.ok(row.context.files.some(file=>file.file==='app/observability.mjs'));}
  }
  assert.equal(readerResult.length,16,'four import outcome keys have individually bound locale decisions');
  assert.equal(outcomeRevisions.length,20,'two neutral translation notices and three unchanged controls have explicit source-context renewals');
  for(const row of [...readerResult,...outcomeRevisions]){
    assert.equal(inventory.items.find(item=>item.id===row.key).localeReviews[row.locale].state,'reviewed');
    assert.ok(row.context.files.some(file=>file.file==='app/reader.js'));
  }
  for(const row of outcomeRevisions){
    const previous=[...ledger.catalogueReviews,...ledger.catalogueRevisions].find(candidate=>hash(JSON.stringify(candidate))===row.supersedesSha256);
    assert.ok(previous);assert.equal(previous.key,row.key);assert.equal(previous.locale,row.locale);
    assert.equal(previous.valueSha256,row.valueSha256,'renewal preserves actual wording and retains the exact historical binding');
  }
  assert.equal(saveFeedback.length,8,'two reachable save-error messages have four locale decisions');
  assert.equal(helpRevisions.length,4,'fresh help reviews explicitly supersede their historical bindings');
  for(const row of [...saveFeedback,...helpRevisions]){
    assert.equal(inventory.items.find(item=>item.id===row.key).localeReviews[row.locale].state,'reviewed');
    assert.ok(row.context.files.some(file=>file.file=== (row.key==='reader.defaults.failed'?'app/reader-settings.mjs':'app/library-reading-preferences.mjs')));
  }
  for(const row of helpRevisions){
    const previous=historical.find(old=>old.key===row.key&&old.locale===row.locale);
    assert.equal(row.supersedesSha256,hash(JSON.stringify(previous)));
  }
  assert.equal(typography.length,8,'two typography labels have four individually bound locale decisions');
  for(const row of typography){
    assert.ok(['prefs.typeface.kai','reader.settings.details'].includes(row.key));
    assert.equal(inventory.items.find(item=>item.id===row.key).localeReviews[row.locale].state,'reviewed');
    assert.ok(row.context.files.some(file=>file.file==='app/reader.js'));
    assert.ok(row.context.files.some(file=>file.file==='app/library-reading-preferences.mjs'));
  }
  for(const row of upload){
    assert.ok(['portal.upload.choose','portal.upload.explanation','portal.upload.intro','portal.upload.retry','portal.upload.storing'].includes(row.key));
    assert.equal(inventory.items.find(item=>item.id===row.key).localeReviews[row.locale].state,'reviewed');
    assert.ok(row.context.files.some(file=>file.file==='app/book-upload-controller.mjs'),'bind both retained-file upload and existing-job resume');
  }
  for(const row of preferenceRecovery){
    assert.ok(['prefs.reload','prefs.conflict','prefs.reloaded','prefs.reloadFailed'].includes(row.key));
    assert.equal(inventory.items.find(item=>item.id===row.key).localeReviews[row.locale].state,'reviewed');
    assert.ok(row.context.files.some(file=>file.file==='app/library-reading-preferences.mjs'),'bind the actual conflict and read-only recovery behavior');
  }
  for(const row of chatScope){
    assert.equal(row.key,'sc.mod');
    assert.equal(inventory.items.find(item=>item.id===row.key).localeReviews[row.locale].state,'reviewed');
    assert.equal(row.review.decision,'rewrite');
    assert.ok(row.context.files.some(file=>file.file==='server/reader-chat.mjs'),'bind the actual conversation-history behavior');
  }
  for(const row of firstUse){
    const item=inventory.items.find(item=>item.id===row.key);
    assert.equal(item.localeReviews[row.locale].state,'reviewed','first-use wording and inspected context must match');
    assert.equal(row.review.decision,'preserve');
    assert.ok(row.context.files.some(file=>file.file==='app/reader-translation.js'),'bind the actual first-use trigger, not only label consumers');
  }
  assert.equal(inventory.counts.reviewedLocaleValues+inventory.auditLedger.reopened.length+inventory.auditLedger.superseded.length,ledger.catalogueReviews.length+ledger.catalogueRevisions.length,'current decisions, unresolved drift and preserved history account for every stored record');
  assert.equal(inventory.counts.unreviewedItems,inventory.items.length-inventory.counts.reviewedItems);
  assert.equal(inventory.auditLedger.structuralDecisions.length,19);
  assert.ok(inventory.auditLedger.structuralDecisions.every(row=>row.currentState==='unknown'));
  assert.equal(inventory.auditLedger.humanReviewed,false);
});

test('an admitted static UI T1 reaches the real pinned Vale; a clean control passes',{skip:!process.env.LEAFHOUR_VALE_BIN&&'explicit pinned Vale path required'},async t=>{
  const root=await mkdtemp(path.join(tmpdir(),'copy-ledger-static-'));t.after(()=>rm(root,{recursive:true,force:true}));
  const repo=fileURLToPath(new URL('../',import.meta.url));
  const version=spawnSync(process.env.LEAFHOUR_VALE_BIN,['--version'],{encoding:'utf8'});
  assert.equal(version.status,0);assert.match(version.stdout,/3\.24\.0/);
  await mkdir(path.join(root,'app/ui-catalogs'),{recursive:true});
  for(const locale of locales)await writeFile(path.join(root,'app/ui-catalogs',locale+'.mjs'),'export default Object.freeze({"a":"Read"});\n');
  for(const [value,exit] of [['Read a book',0],['Retry the receipt',1]]){
    await writeFile(path.join(root,'app/view.mjs'),'label.textContent='+JSON.stringify(value)+';\n');
    const inventory=await collectCopy({root}),candidate=inventory.candidates[0];
    const review={candidateId:candidate.id,locale:'en',by:'agent',valueSha256:candidate.sha256,sourceSha256:inventory.source.inputs.find(input=>input.file===candidate.file).sha256,surface:'synthetic navigation button',trigger:'open the fixture',rationale:'Synthetic explicit visible label admission tests the real lint seam.',state:'reviewed'};
    const outDir=path.join(root,exit?'t1':'clean');await exportCopy({inventory,outDir,reviews:[review]});
    const manifest=JSON.parse(await readFile(path.join(outDir,'manifest.json'),'utf8'));
    const entry=manifest.items.find(item=>item.id===candidate.id);
    assert.equal(entry.kind,'static-literal');assert.equal(entry.review.by,'agent');
    const result=spawnSync(process.env.LEAFHOUR_VALE_BIN,['--config',path.join(repo,'.vale.ini'),'--output','JSON',path.join(outDir,'en.txt')],{encoding:'utf8'});
    assert.equal(result.status,exit,result.stdout+result.stderr);
    const alerts=Object.values(JSON.parse(result.stdout)).flat();
    if(exit)assert.ok(alerts.some(alert=>alert.Check==='Leafhour.DevSpeak'&&alert.Line===entry.startLine&&alert.Severity==='error'));
    else assert.equal(alerts.length,0);
  }
});


test('consent modal context renews only six unchanged labels and keeps the sixty historical unknowns',async()=>{
 const root=fileURLToPath(new URL('../',import.meta.url)),inventory=await historicalReviewInventory(root);await module.loadCopyLedger({root,inventory});
 const ledger=JSON.parse(await readFile(path.join(root,'docs/copy/copy-ledger.json'),'utf8')),file='docs/verification/2026-11-11-get-488-consent-modal/copy-decisions.json';
 const revisions=ledger.catalogueRevisions.filter(row=>row.evidence.file===file),evidence={};
 for(const name of new Set([...ledger.catalogueReviews,...ledger.catalogueRevisions,...ledger.structuralDecisions].map(row=>row.evidence.file)))evidence[name]=JSON.parse(await readFile(path.join(root,name),'utf8'));
 assert.equal(hash(JSON.stringify(ledger.catalogueRevisions.slice(0,420))),'c3ab29e73f7f592f57c1258c65be3595c226ecacff99e9c7c5088fdba07b2ccc');
 const expected=[...locales.map(locale=>['sc.mod',locale]),['chat.settings','ja'],['cm','ja']].map(row=>JSON.stringify(row)).sort();
 assert.equal(revisions.length,6);assert.equal(evidence[file].length,6);assert.deepEqual(revisions.map(row=>JSON.stringify([row.key,row.locale])).sort(),expected);
 for(const row of revisions){
  const previous=[...ledger.catalogueReviews,...ledger.catalogueRevisions].find(candidate=>hash(JSON.stringify(candidate))===row.supersedesSha256),record=evidence[file][row.evidence.index],item=inventory.items.find(item=>item.id===row.key);
  assert.ok(previous);assert.equal(previous.key,row.key);assert.equal(previous.locale,row.locale);assert.equal(previous.valueSha256,row.valueSha256);assert.equal(record.before,record.after);assert.equal(row.review.decision,'preserve');assert.equal(record.humanReviewed,false);
  assert.equal(record.contextChange.predecessorSha256,row.supersedesSha256);assert.deepEqual(record.contextChange.currentConsumers,item.consumers);assert.equal(item.localeReviews[row.locale].state,'reviewed');
  assert.deepEqual(record.contextChange.changedFiles.map(row=>row.file),['app/library-chat.mjs']);
  for(const changed of record.contextChange.changedFiles){assert.equal(changed.beforeSha256,previous.context.files.find(file=>file.file===changed.file).sha256);assert.equal(changed.afterSha256,await historicalSourceHash(root,changed.file));}
 }
 const before=module.applyCopyLedger({inventory:structuredClone(inventory),ledger:{...ledger,catalogueRevisions:ledger.catalogueRevisions.filter(row=>row.evidence.file!==file)},evidence});
 assert.equal(before.auditLedger.reopened.length,66);assert.equal(inventory.auditLedger.reopened.length,60);
 assert.deepEqual(inventory.auditLedger.reopened,before.auditLedger.reopened.filter(row=>!expected.includes(JSON.stringify([row.key,row.locale]))));
});

test('ready-clip copy review renews only sixteen inspected values and preserves all unknown history',async()=>{
 const root=fileURLToPath(new URL('../',import.meta.url)),inventory=await historicalReviewInventory(root);await module.loadCopyLedger({root,inventory});
 const ledger=JSON.parse(await readFile(path.join(root,'docs/copy/copy-ledger.json'),'utf8')),parent=ledger.catalogueRevisions.slice(0,458),revisions=ledger.catalogueRevisions.slice(458),evidence={};
 for(const file of new Set([...ledger.catalogueReviews,...ledger.catalogueRevisions,...ledger.structuralDecisions].map(row=>row.evidence.file)))evidence[file]=JSON.parse(await readFile(path.join(root,file),'utf8'));
 const records=evidence[readyClipEvidenceFile],inputs=new Map(inventory.source.inputs.map(file=>[file.file,file.sha256])),pairs=rows=>rows.map(row=>JSON.stringify([row.key,row.locale])).sort();
 assert.equal(ledger.catalogueReviews.length,311);assert.equal(ledger.catalogueRevisions.length,474);assert.equal(revisions.length,16);assert.equal(records.length,16);
 assert.equal(hash(JSON.stringify(ledger.catalogueReviews)),'bb9aa21dce94d0cabe9f962bd7fe76088530e3bae96804c9b8291c01f5bf53ad');
 assert.equal(hash(JSON.stringify(parent)),'1a59a0ca9283459f2e57b4cde1c8d0df696e97dcc6b34f788af482d17c2080af','all 458 predecessor revisions remain exactly serialized');
 assert.equal(hash(JSON.stringify(ledger.structuralDecisions)),'201913f80a9fd2276d3ddd4c8c37813a7f498d82284726ed3383c13be89d74b2');
 assert.deepEqual(pairs(revisions),pairs(sourceNarrationRenewalKeys.flatMap(key=>locales.map(locale=>({key,locale})))));
 for(const [index,row]of revisions.entries()){
  const previous=parent.find(old=>hash(JSON.stringify(old))===row.supersedesSha256),record=records[index],item=inventory.items.find(item=>item.id===row.key);assert.ok(previous);assert.equal(previous.evidence.file,pausedResumeEvidenceFile);assert.equal(previous.key,row.key);assert.equal(previous.locale,row.locale);assert.equal(previous.valueSha256,row.valueSha256);
  assert.equal(ledger.catalogueRevisions.filter(next=>next.supersedesSha256===row.supersedesSha256).length,1,'an exact predecessor has one successor without forks');
  assert.deepEqual(row.evidence,{file:readyClipEvidenceFile,index,recordSha256:hash(JSON.stringify(record))});assert.equal(record.before,record.after);assert.equal(record.after,item.values[row.locale].value);assert.equal(hash(record.after),row.valueSha256);assert.equal(record.reviewedBy,'agent');assert.equal(record.humanReviewed,false);assert.equal(row.review.decision,'preserve');assert.equal(row.review.exposure,previous.review.exposure);assert.ok(record.localeCheck.length>20);assert.ok(record.sourceFacts.length>=8);
  assert.equal(item.localeReviews[row.locale].state,'reviewed');assert.equal(item.localeReviews[row.locale].evidence.file,readyClipEvidenceFile);assert.deepEqual(record.inspectedFiles,row.context.files.map(file=>file.file));for(const file of row.context.files)assert.equal(file.sha256,inputs.get(file.file),'current evidence binds current physical source bytes');
  assert.deepEqual(record.contextChange,{predecessorSha256:row.supersedesSha256,predecessorConsumersSha256:previous.context.consumersSha256,currentConsumers:item.consumers,changedFiles:[{file:'app/reader-audio.js',beforeSha256:previous.context.files.find(file=>file.file==='app/reader-audio.js').sha256,afterSha256:inputs.get('app/reader-audio.js')}],addedFiles:[{file:'app/audio-state.mjs',sha256:inputs.get('app/audio-state.mjs')}]});
  assert.deepEqual(item.consumers,[],'source inspection cannot claim repaired static discovery');assert.equal(row.context.consumersSha256,hash(JSON.stringify(item.consumers)));assert.deepEqual(row.context.files.filter(file=>!['app/audio-state.mjs','app/reader-audio.js'].includes(file.file)),previous.context.files.filter(file=>file.file!=='app/reader-audio.js'));
 }
 const before=module.applyCopyLedger({inventory:structuredClone(inventory),ledger:{...ledger,catalogueRevisions:parent},evidence}),renewed=new Set(pairs(revisions));assert.equal(before.auditLedger.reopened.length,76);assert.equal(inventory.auditLedger.reopened.length,60);assert.deepEqual(inventory.auditLedger.reopened,before.auditLedger.reopened.filter(row=>!renewed.has(JSON.stringify([row.key,row.locale]))));
 assert.equal(inventory.counts.reviewedLocaleValues,before.counts.reviewedLocaleValues+16);assert.equal(inventory.counts.reviewedLocaleValues,251);assert.equal(inventory.counts.reviewedItems,45);assert.equal(inventory.auditLedger.humanReviewed,false);assert.equal(inventory.auditLedger.structuralDecisions.length,19);assert.ok(inventory.auditLedger.structuralDecisions.every(row=>row.currentState==='unknown'));
});
