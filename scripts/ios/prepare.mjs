import {readFileSync,writeFileSync} from 'node:fs';
import {releaseDecision,releaseMetadata,validateSemanticRelease} from './release-policy.mjs';
import {verifyReceiptProvenance,decodeReceiptArchive} from './receipt-provenance.mjs';
import {classifyIOSReleaseChanges} from './release-changes.mjs';
import {compareAppleVersions,recoverAppleVersionBaseline} from './apple-version-baseline.mjs';

export async function prepare({github,context,core,env=process.env}) {
  const repository=context.payload.repository.full_name;
  const {owner,repo}=context.repo;
  const branch=await github.rest.repos.getBranch({owner,repo,branch:'main'});
  const tip=branch.data.commit.sha;
  const ci=context.payload.workflow_run;
  const sha=context.eventName==='workflow_run'?ci.head_sha:context.sha;
  let ciRunId=ci?.id;
  let ciVerified=false;
  if(context.eventName==='workflow_dispatch') {
    const runs=await github.rest.actions.listWorkflowRuns({owner,repo,workflow_id:'ci.yml',head_sha:sha,event:'push',per_page:100});
    const latest=runs.data.workflow_runs.sort((a,b)=>b.id-a.id)[0];
    ciVerified=latest?.head_branch==='main' && latest?.head_repository?.full_name===repository && latest?.status==='completed' && latest?.conclusion==='success';
    ciRunId=latest?.id;
  }
  const decision=releaseDecision({event:context.eventName,ref:context.ref,sha,tip,ci,repository,enabled:env.IOS_TESTFLIGHT_ENABLED==='true',automatic:env.IOS_AUTOMATIC_TESTFLIGHT==='true',publish:env.PUBLISH_TESTFLIGHT==='true',ciVerified});
  let previousReceipt,versionBaseline;
  if(decision.publish) {
    // The server's status=success index can lag a completed reconciliation.
    // Enumerate the workflow, filter locally, and re-read provenance by run ID.
    const allRuns=[...new Map((await github.paginate(github.rest.actions.listWorkflowRuns,{owner,repo,workflow_id:'release-ios.yml',branch:'main',per_page:100})).map(run=>[run.id,run])).values()];
    const runs=allRuns.filter(run=>run.status==='completed'&&run.conclusion==='success');
    const artifactCache=new Map(),archiveCache=new Map();
    const getArtifacts=async id=>{
      if(!artifactCache.has(String(id))) {
        const {data}=await github.rest.actions.listWorkflowRunArtifacts({owner,repo,run_id:Number(id),per_page:100});
        if(!Number.isSafeInteger(data.total_count)||data.total_count!==data.artifacts.length)throw Error('Incomplete release evidence artifact inventory');
        artifactCache.set(String(id),data.artifacts);
      }
      return artifactCache.get(String(id));
    };
    const getArchive=async artifact=>{
      if(!archiveCache.has(artifact.id))archiveCache.set(artifact.id,Buffer.from((await github.rest.actions.downloadArtifact({owner,repo,artifact_id:artifact.id,archive_format:'zip'})).data));
      return archiveCache.get(artifact.id);
    };
    const proof={getRun:async id=>(await github.rest.actions.getWorkflowRun({owner,repo,run_id:Number(id)})).data};
    // Bound concurrent read-only API requests while considering semantic order,
    // rather than trusting whichever reconciliation happened most recently.
    for(let offset=0;offset<runs.length;offset+=4)await Promise.all(runs.slice(offset,offset+4).filter(run=>String(run.id)!==String(context.runId)).map(run=>getArtifacts(run.id)));
    for(const run of runs.sort((a,b)=>b.id-a.id)) {
      if(String(run.id)===String(context.runId))continue;
      const artifacts=await getArtifacts(run.id);
      const artifact=artifacts.find(item=>item.name==='ios-testflight-receipt' && !item.expired && item.size_in_bytes<=65536);
      if(!artifact)continue;
      let receipt;
      try {receipt=decodeReceiptArchive(await getArchive(artifact),artifact);}catch{continue;}
      if(!await verifyReceiptProvenance(artifact,receipt,{appId:env.IOS_APP_ID,bundleId:env.IOS_BUNDLE_ID},proof))continue;
      if(!previousReceipt||compareAppleVersions(receipt.version,previousReceipt.version)>0)previousReceipt=receipt;
    }
    if(previousReceipt) {
      versionBaseline=await recoverAppleVersionBaseline({successfulRuns:runs.filter(run=>String(run.id)!==String(context.runId)),getArtifacts,getArchive,proof,
        getOriginalRuns:async()=>allRuns,
        identity:{appId:env.IOS_APP_ID,bundleId:env.IOS_BUNDLE_ID},afterVersion:previousReceipt.version});
      if(versionBaseline) {
        writeFileSync('apple-version-baseline.json',JSON.stringify(versionBaseline,null,2)+'\n');
        decision.reason+='; semantic version follows independently verified Apple state (original publication remains unsuccessful)';
      }else if(context.eventName==='workflow_run') {
        const comparison=await github.rest.repos.compareCommitsWithBasehead({owner,repo,basehead:`${previousReceipt.commitSha}...${sha}`,per_page:100});
        const change=await classifyIOSReleaseChanges({comparison:comparison.data,baseSha:previousReceipt.commitSha,headSha:sha,
          readBaseFile:async path=>(await github.rest.repos.getContent({owner,repo,path,ref:previousReceipt.commitSha})).data,
          readCommit:async commit_sha=>(await github.rest.git.getCommit({owner,repo,commit_sha})).data,
          readTree:async tree_sha=>(await github.rest.git.getTree({owner,repo,tree_sha,recursive:'1'})).data});
        if(!change.releaseRelevant){decision.publish=false;decision.reason=change.reason+(change.comparisonProof?'; complete-tree evidence: '+JSON.stringify(change.comparisonProof):'');}
      }
    }
  }
  core.setOutput('publish',String(decision.publish));
  core.setOutput('sha',sha);
  await core.summary.addHeading('Leafhour TestFlight decision').addRaw(decision.reason).write();
  if(!decision.publish)return;
  if(!previousReceipt)throw Error('A trusted Apple release receipt is required before semantic version advancement');
  const release=JSON.parse(readFileSync('apps/ios/release.json','utf8'));
  const version=env.VERSION_OVERRIDE || release.marketingVersion;
  const sameRelease=!versionBaseline && previousReceipt?.commitSha===sha && previousReceipt.version===version;
  if(!sameRelease) {
    const previousVersion=versionBaseline?.version??previousReceipt.version;
    if(!env.VERSION_OVERRIDE && (release.previousMarketingVersion!==previousVersion || !['patch','minor','major'].includes(release.changeType)))throw Error('Record the trusted previous marketing version and semantic change type before release');
    validateSemanticRelease({previousVersion,version,...(!env.VERSION_OVERRIDE?{changeType:release.changeType}:{})});
  }
  const metadata=releaseMetadata({version,runNumber:String(context.runNumber),offset:env.IOS_BUILD_NUMBER_OFFSET||'0',sha});
  if(!/^\d+$/.test(env.IOS_APP_ID??'') || !/^[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+$/.test(env.IOS_BUNDLE_ID??''))throw Error('Verified IOS_APP_ID and IOS_BUNDLE_ID are required');
  const plan={...metadata,repository,appId:env.IOS_APP_ID,bundleId:env.IOS_BUNDLE_ID,runId:String(context.runId),ciRunId:String(ciRunId)};
  writeFileSync('release-plan.json',JSON.stringify(plan,null,2)+'\n');
}
