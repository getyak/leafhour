import {decodePlanArchive,decodeObservationArchive,verifyOriginalPlan,verifySourceRun} from './receipt-provenance.mjs';
import {validBuildNumber} from './release-policy.mjs';

export function compareAppleVersions(a,b) {
  const parts=value=>{
    if(typeof value!=='string'||value.length>18||!/^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/.test(value))throw Error('Invalid Apple semantic version');
    const result=value.split('.').map(Number);
    if(!result.every(Number.isSafeInteger))throw Error('Unsafe Apple semantic version');
    return result;
  };
  const left=parts(a),right=parts(b);
  for(let i=0;i<3;i++)if(left[i]!==right[i])return left[i]<right[i]?-1:1;
  return 0;
}
function artifactMatches(artifact,name,run) {
  if(artifact?.name!==name||artifact.expired||!Number.isSafeInteger(artifact.id)||artifact.id<=0||!Number.isSafeInteger(artifact.size_in_bytes)||artifact.size_in_bytes<=0||artifact.size_in_bytes>65536||!/^sha256:[a-f0-9]{64}$/.test(artifact.digest??'')||String(artifact.workflow_run?.id)!==String(run.id)||artifact.workflow_run?.head_branch!=='main'||artifact.workflow_run?.head_sha!==run.head_sha)throw Error('Apple version evidence artifact provenance differs');
}
function appleMatches(apple,identity) {
  compareAppleVersions(apple?.version,apple?.version);
  if(apple.appId!==identity.appId||apple.bundleId!==identity.bundleId||!validBuildNumber(apple.buildNumber)||apple.uploadState!=='COMPLETE'||apple.processingState!=='VALID'||![apple.buildId,apple.uploadId].every(id=>typeof id==='string'&&/^[A-Za-z0-9][A-Za-z0-9-]{0,127}$/.test(id)))throw Error('Exact VALID Apple version evidence is required');
}
function tupleMatches(plan,apple) {
  return ['appId','bundleId','version','buildNumber'].every(key=>plan[key]===apple[key]);
}

// This proves a version fact, never an IPA digest, successful publication or
// binary/source equivalence. Both bounded archives are independently verified.
export async function verifyAppleVersionBaseline({originalArtifact,originalBytes,observationArtifact,observationBytes,identity,proof}) {
  const plan=decodePlanArchive(originalBytes,originalArtifact);
  const apple=decodeObservationArchive(observationBytes,observationArtifact);
  appleMatches(apple,identity);
  const original=await verifyOriginalPlan(plan,identity,plan.runId,proof);
  if(original.status!=='completed'||!['failure','cancelled','timed_out'].includes(original.conclusion))throw Error('Version recovery requires a terminal unsuccessful original release');
  artifactMatches(originalArtifact,'ios-release-plan',original);
  const observation=await verifySourceRun(String(observationArtifact.workflow_run?.id),proof);
  if(observation.status!=='completed'||observation.conclusion!=='success'||observation.event!=='workflow_dispatch'||observation.id===original.id)throw Error('Version recovery requires a successful read-only reconciliation');
  artifactMatches(observationArtifact,'ios-processing-observation',observation);
  if(!tupleMatches(plan,apple))throw Error('Apple observation differs from the original plan tuple');
  const evidence=(run,artifact)=>({runId:String(run.id),artifactId:artifact.id,artifactDigest:artifact.digest,commitSha:run.head_sha});
  return {schemaVersion:1,kind:'verified-apple-version',appId:apple.appId,bundleId:apple.bundleId,version:apple.version,buildNumber:apple.buildNumber,
    original:{...evidence(original,originalArtifact),ciRunId:plan.ciRunId},observation:evidence(observation,observationArtifact),
    apple:Object.fromEntries(['appId','bundleId','version','buildNumber','buildId','uploadId','uploadState','processingState'].map(key=>[key,apple[key]]))};
}

// Legacy observations have no original-run field. Join them only to one verified
// original plan with the exact app/bundle/version/build tuple; reject ambiguity.
// Original-run IDs, source/CI and both artifact digests are retained separately.
export async function recoverAppleVersionBaseline({successfulRuns,getOriginalRuns,getArtifacts,getArchive,identity,proof,afterVersion}) {
  let originals,best;
  const seen=new Map();
  for(const run of successfulRuns) {
    const artifacts=await getArtifacts(run.id);
    const observations=artifacts.filter(a=>a.name==='ios-processing-observation'&&!a.expired);
    if(observations.length>1)throw Error('Ambiguous Apple observation artifacts');
    if(!observations.length)continue;
    const artifact=observations[0];
    // Verify the trusted container before using any version from its JSON.
    const observedRun=await verifySourceRun(String(run.id),proof);
    if(observedRun.status!=='completed'||observedRun.conclusion!=='success'||observedRun.event!=='workflow_dispatch')throw Error('Apple observation is not a successful reconciliation');
    artifactMatches(artifact,'ios-processing-observation',observedRun);
    const bytes=await getArchive(artifact),apple=decodeObservationArchive(bytes,artifact);
    appleMatches(apple,identity);
    if(compareAppleVersions(apple.version,afterVersion)<=0)continue;
    if(!originals) {
      originals=[];
      const candidates=(await getOriginalRuns()).filter(candidate=>candidate.status==='completed'&&['failure','cancelled','timed_out'].includes(candidate.conclusion));
      const listed=new Map();
      for(let offset=0;offset<candidates.length;offset+=4)await Promise.all(candidates.slice(offset,offset+4).map(async candidate=>listed.set(candidate.id,await getArtifacts(candidate.id))));
      for(const candidate of candidates) {
        const plans=listed.get(candidate.id).filter(a=>a.name==='ios-release-plan'&&!a.expired);
        if(plans.length>1)throw Error('Ambiguous original release plan artifacts');
        if(!plans.length)continue;
        const originalArtifact=plans[0];
        artifactMatches(originalArtifact,'ios-release-plan',candidate);
        const originalBytes=await getArchive(originalArtifact),plan=decodePlanArchive(originalBytes,originalArtifact);
        originals.push({originalArtifact,originalBytes,plan});
      }
    }
    const matches=originals.filter(({plan})=>tupleMatches(plan,apple));
    if(matches.length!==1)throw Error('Apple observation needs one unambiguous original plan');
    const baseline=await verifyAppleVersionBaseline({...matches[0],observationArtifact:artifact,observationBytes:bytes,identity,proof});
    const key=baseline.version+'|'+baseline.buildNumber,prior=seen.get(key);
    if(prior&&(prior.apple.buildId!==baseline.apple.buildId||prior.apple.uploadId!==baseline.apple.uploadId||prior.original.runId!==baseline.original.runId))throw Error('Conflicting Apple version evidence');
    seen.set(key,baseline);
    if(!best||compareAppleVersions(baseline.version,best.version)>0)best=baseline;
  }
  return best;
}
