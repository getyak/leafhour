import {macDownloadRoute,macDownloadURL,macReleaseRecord,macReleaseRecordRoute,promoteMacRelease} from '../server/macos-release-channel.mjs';

async function verifiedRecord() {
  let input = '';
  for await (const chunk of process.stdin.setEncoding('utf8')) {
    input += chunk;
    if (input.length > 4096) throw Error('Mac release record too large');
  }
  return macReleaseRecord(JSON.parse(input));
}

async function verifyPublicChannel(record) {
  const site = 'https://leafhour.com';
  const request = pathname => fetch(site+pathname,{
    cache:'no-store',redirect:'manual',signal:AbortSignal.timeout(15000)
  });
  for (let attempt=0;attempt<5;attempt++) {
    try {
      const [legacy,channel,download] = await Promise.all([
        request('/release.json'),request(macReleaseRecordRoute),request(macDownloadRoute)
      ]);
      const target = macDownloadURL(record.version);
      const [legacyRelease,publicRecord] = await Promise.all([legacy.json(),channel.json()]);
      if (!legacy.ok || legacyRelease.macOSVersion !== record.version || !channel.ok ||
          JSON.stringify(macReleaseRecord(publicRecord)) !== JSON.stringify(record) ||
          publicRecord.downloadURL !== target || download.status !== 302 ||
          download.headers.get('location') !== target) throw Error('Public Mac update does not match the verified release');
      return;
    } catch (error) {
      if (attempt === 4) throw error;
      await new Promise(resolve=>setTimeout(resolve,3000));
    }
  }
}

const [command,dataDir] = process.argv.slice(2);
try {
  const record = await verifiedRecord();
  if (command === 'promote' && dataDir) {
    console.log(JSON.stringify(await promoteMacRelease(dataDir,record)));
  } else if (command === 'verify' && !dataDir) {
    await verifyPublicChannel(record);
    console.log('The public Mac update and download match ' + record.version + '.');
  } else {
    throw Error('Expected promote <data directory> or verify');
  }
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
}
