import {completeReleaseTreeChanges} from './release-tree-comparison.mjs';

// Finite Release-equivalence proofs for reviewed shared inputs. These are Git
// blob IDs, not commit IDs. Unknown dependency/project blobs remain relevant;
// a patch or directory-wide exemption cannot establish equivalence.
const reviewedPairs=new Map([
  ['apps/ios/project.yml',['6f4f1640cecae45e2ee86f692df8bdeb840ac640','026bfb94225bb058ceb725147f3678cd2df3d5a8']],
  ['apps/ios/Leafhour.xcodeproj/project.pbxproj',['7020d4306d650f6d8680b77e055c213727295e03','5c0645ea7ce691dd3e98d37a4eaa48da66f66c7b']],
  ['apps/ios/Leafhour/VideoAcceptanceFixture.swift',['352f1e568158996348fdef37d69746b2e46a07fd','8299124e331c20d8cce23db6150bcff0b0086839']],
  // GET-486 adds only pinned @breezystack/lamejs for server MP3 encoding.
  // The reviewed Release project/archive graph does not import, execute or
  // bundle root npm dependencies. Both exact endpoints are required; all
  // native/build/signing graph changes still trigger normal release checks.
  ['package.json',['4fbcbe486d1a14f4b7bede2eabb6c6a6f8f0156f','4c839e5f188de5fb624c706b311beb3d5e206367']],
  ['package-lock.json',['9e5bfde9d3a340f698cdb4b4eb72040bc6b48278','565661a8f076611325b63488d2c6c72d6b76dc9f']],
  // The exact Web-only change adds reader-audio-controls to AUDIO_PUBLIC_FILES.
  // Native archives neither invoke this builder nor bundle its Web output.
  // Future edits to this shared tool still require a new finite proof.
  ['tools/build-reader-web.mjs',['119de68cc6e651fa6ca61aee5145c572eb3ff81b','ce03d42d06bf07942cfd4b6829ea1f95bd915a39']],
]);
const qaOnly=new Set([
  'apps/ios/Config/GET328Acceptance.xcconfig',
  'apps/ios/Config/GET328Acceptance-Info.plist',
  'apps/ios/Leafhour.xcodeproj/xcshareddata/xcschemes/LeafhourGET328CurrentAcceptance.xcscheme',
]);
const decisionOnly=new Set(['scripts/ios/prepare.mjs','scripts/ios/release-changes.mjs','scripts/ios/release-tree-comparison.mjs']);
// The copy ledger and two lint data files validate host-side editorial evidence;
// the native archive, signing and upload graph neither executes nor bundles them. Keep this exact-path
// exception narrow: other scripts still require their own archive-impact proof.
const hostOnly=new Set(['scripts/copy-ledger.mjs','tools/copy-lint-debt.json','tools/copy-lint-allowances.json','tools/ci-resource-plan.mjs','tools/generate-get328-alice-pdf73.mjs',
  'scripts/ios/get328_build_only.py','scripts/ios/build_only_budget.py','scripts/ios/verify-get328-app-traits.mjs',
  // Public software export inventory and local-only homepage server: neither
  // is read by project.yml, archive.sh, signing, upload or receipt validation.
  'release-files.json','tools/preview-homepage.mjs','tools/check-public-build.mjs',
  // Standalone host HTTP dispatch fencing. No native archive/build/signing
  // input imports or invokes this module; neighboring tooling stays relevant.
  'tools/production-request-once.mjs',
  // Linux runtime entry and service units are never imported, executed or
  // bundled by the iOS project, archive, signing or upload graph.
  'apps/hosted/server.mjs','apps/web/Caddyfile','infra/linux/leafhour-hosted.service','infra/linux/leafhour-web.service','infra/linux/leafhour-tunnel.service','infra/linux/README.md']);
const statuses=new Set(['added','modified','removed','renamed','copied','changed','unchanged']);
const isSha=value=>typeof value==='string' && /^[a-f0-9]{40}$/.test(value);
const isPath=value=>typeof value==='string' && value.length>0 && !/[\\\0\r\n]/.test(value)
  && !value.split('/').some(part=>part==='' || part==='.' || part==='..');
const relevant=reason=>({releaseRelevant:true,reason});

// Current archive-layout contract: the default Leafhour Release archive does
// not consume these tests, QA configuration/scheme, web/service or prose paths.
// A future build graph that consumes them must update this classifier in the
// same reviewed change. Unknown inputs remain relevant, including CI/dependency
// files; archive/upload/signing/provenance helpers are not decision-only.
function nonBinary(path) {
  return qaOnly.has(path) || decisionOnly.has(path) || hostOnly.has(path)
    || /^(apps\/ios\/(?:LeafhourUITests\/|LeafhourAppTests\/|LeafhourCore\/Tests\/|verification\/)|apps\/(?:api|agent)\/|tests\/|docs\/|_briefs\/|app\/|server\/|api\/|catalog\/)/.test(path)
    || /^(?:AGENTS\.md|DESIGN\.md|PRODUCT\.md|LICENSE|README(?:\.[A-Za-z-]+)?\.md|SECURITY(?:\.[A-Za-z-]+)?\.md)$/.test(path);
}

/** Only a trusted Apple receipt may supply baseSha. This function does no I/O
 * except exact baseline metadata reads supplied by the existing GitHub client. */
export async function classifyIOSReleaseChanges({comparison,baseSha,headSha,readBaseFile,readCommit,readTree}) {
  if(!isSha(baseSha) || !isSha(headSha) || !comparison
    || !['ahead','identical'].includes(comparison.status)
    || comparison.base_commit?.sha!==baseSha || comparison.merge_base_commit?.sha!==baseSha
    || !Array.isArray(comparison.files)
    || (comparison.status==='identical' && (headSha!==baseSha || comparison.files.length!==0))) {
    return relevant('Cannot prove a complete comparison from the trusted receipt commit');
  }
  let files=comparison.files,comparisonProof;
  if(files.length>=300) {
    // Compare's first-page file list is capped at 300. It cannot authorize a
    // skip; only independently commit-bound, content-verified full trees can.
    if(typeof readCommit!=='function' || typeof readTree!=='function')return relevant('Cannot prove a complete comparison from the trusted receipt commit');
    ({files,proof:comparisonProof}=await completeReleaseTreeChanges({baseSha,headSha,comparison,readCommit,readTree}));
  }
  const pending=[];
  for(const file of files) {
    if(!file || !isPath(file.filename) || !statuses.has(file.status) || !isSha(file.sha)
      || (file.previous_filename!==undefined && !isPath(file.previous_filename))
      || (file.status==='renamed' && !file.previous_filename)) return relevant('Unrecognized change metadata');
    if(comparisonProof) {
      const endpoints=[file.before,file.after].filter(Boolean);
      if(endpoints.some(entry=>entry.type!=='blob'||!['100644','100755'].includes(entry.mode))
        || (file.before&&file.after&&file.before.mode!==file.after.mode))return relevant('Release input mode or type changed: '+file.filename);
    }
    const paths=[file.filename,...(file.previous_filename ? [file.previous_filename] : [])];
    for(const path of paths) {
      if(nonBinary(path)) continue;
      const pair=reviewedPairs.get(path);
      if((comparisonProof&&(file.before?.mode!=='100644'||file.after?.mode!=='100644')) || !pair || path!==file.filename || file.status!=='modified' || file.previous_filename!==undefined || file.sha!==pair[1]) {
        return relevant('Release product or unreviewed build input changed: '+path);
      }
      pending.push({path,before:pair[0]});
    }
  }
  for(const {path,before} of pending) {
    let base;
    try {base=await readBaseFile(path);} catch {
      // A permission/provider failure cannot authorize either a skip or an
      // unnecessary upload. Keep the preparation job failed and make no plan.
      throw Error('Cannot verify Release-equivalent baseline metadata for '+path);
    }
    if(base?.type!=='file' || base.path!==path || base.sha!==before) return relevant('Release equivalence has a different baseline: '+path);
  }
  return {releaseRelevant:false,reason:'Only non-binary tests/support or exact reviewed Release-equivalent changes since the trusted Apple VALID receipt',...(comparisonProof?{comparisonProof}:{})};
}
