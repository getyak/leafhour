import path from 'node:path';
import {randomUUID} from 'node:crypto';
import {open,readFile,rename,unlink} from 'node:fs/promises';
import {macReleaseVersion} from '../app/beta-channel.mjs';

export const macReleaseRecordName = 'macos-release.json';
export const macReleaseRecordRoute = '/api/public/macos-release';
export const macDownloadRoute = '/downloads/macos';

function versionParts(version) {
  if (typeof version !== 'string' || !/^(?:0|[1-9]\d*)(?:\.(?:0|[1-9]\d*)){2}$/.test(version)) {
    throw Error('Invalid Mac release version');
  }
  const parts = version.split('.').map(Number);
  if (!parts.every(Number.isSafeInteger)) throw Error('Invalid Mac release version');
  return parts;
}

function compareVersions(left,right) {
  const before = versionParts(right);
  const after = versionParts(left);
  const changed = after.findIndex((part,index)=>part !== before[index]);
  return changed < 0 ? 0 : after[changed]-before[changed];
}

export function macDownloadURL(version) {
  versionParts(version);
  return 'https://github.com/getyak/leafhour/releases/download/macos-v' + version + '/Leafhour.dmg';
}

export function macReleaseRecord(value) {
  const {version,build,sha256,sourceCommit} = value ?? {};
  versionParts(version);
  if (!Number.isSafeInteger(build) || build < 1 ||
      typeof sha256 !== 'string' || !/^[a-f0-9]{64}$/.test(sha256) ||
      typeof sourceCommit !== 'string' || !/^[a-f0-9]{40}$/.test(sourceCommit)) {
    throw Error('Invalid Mac release record');
  }
  return {version,build,sha256,sourceCommit};
}

async function readRecord(file) {
  try {
    const bytes = await readFile(file);
    if (bytes.length > 4096) throw Error('Mac release record too large');
    return macReleaseRecord(JSON.parse(bytes));
  } catch (error) {
    if (error.code === 'ENOENT') return null;
    throw error;
  }
}

// The release operator holds an exclusive flock across the read and rename.
export async function promoteMacRelease(dataDir, input) {
  const record = macReleaseRecord(input);
  if (compareVersions(record.version,macReleaseVersion) < 0) {
    throw Error('Mac release predates the Web fallback');
  }
  const file = path.join(dataDir,macReleaseRecordName);
  const previous = await readRecord(file);
  if (previous) {
    if (JSON.stringify(previous) === JSON.stringify(record)) return previous;
    if (compareVersions(record.version,previous.version) <= 0 || record.build <= previous.build) {
      throw Error('Mac release version and build must advance together');
    }
  }

  const pending = file + '.' + randomUUID() + '.pending';
  const handle = await open(pending,'wx',0o600);
  try {
    try {
      await handle.writeFile(JSON.stringify(record)+'\n');
      await handle.sync();
    } finally {
      await handle.close();
    }
    await rename(pending,file);
  } catch (error) {
    await unlink(pending).catch(()=>{});
    throw error;
  }
  return record;
}

export function createMacReleaseRoutes({dataDir,webDir,sourceCommit}) {
  const file = path.join(dataDir,macReleaseRecordName);
  const webManifest = path.join(webDir,'release.json');
  let lastGood = null;

  return async ({req,res,pathname,send}) => {
    if (!['/release.json',macDownloadRoute,macReleaseRecordRoute].includes(pathname)) return false;
    if (!['GET','HEAD'].includes(req.method)) {
      res.setHeader('Allow','GET, HEAD');
      send(405,{error:'不支持这个请求'});
      return true;
    }

    // A bad local read cannot replace the last valid channel in this process.
    const current = await readRecord(file).catch(()=>null);
    if (current && (!lastGood || compareVersions(current.version,lastGood.version) > 0)) lastGood = current;
    let built;
    if (pathname === '/release.json' || !lastGood) {
      built = JSON.parse(await readFile(webManifest,'utf8'));
      if (built.sourceCommit !== sourceCommit) throw Error('Web release identity mismatch');
    }
    const version = lastGood?.version ?? built.macOSVersion;
    const downloadURL = macDownloadURL(version);
    if (pathname === '/release.json') {
      send(200,{...built,macOSVersion:version});
    } else if (pathname === macDownloadRoute) {
      res.setHeader('Location',downloadURL);
      send(302,'','text/plain');
    } else {
      send(200,{...(lastGood ?? {version}),downloadURL});
    }
    return true;
  };
}
