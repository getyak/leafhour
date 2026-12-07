import test from 'node:test';
import assert from 'node:assert/strict';
import os from 'node:os';
import path from 'node:path';
import {mkdtemp,readdir,readFile,rm} from 'node:fs/promises';
import {promoteMacRelease} from '../server/macos-release-channel.mjs';

const mac11 = {version:'0.11.0',build:12,sha256:'a'.repeat(64),sourceCommit:'b'.repeat(40)};
const mac12 = {...mac11,version:'0.12.0',build:13,sha256:'c'.repeat(64)};

test('repeat and rejected public Mac releases preserve the last verified record',async t=>{
  const dir = await mkdtemp(path.join(os.tmpdir(),'leafhour-mac-channel-'));
  t.after(()=>rm(dir,{recursive:true,force:true}));
  const file = path.join(dir,'macos-release.json');

  await assert.rejects(promoteMacRelease(dir,{...mac11,version:'0.10.0'}),/fallback/);
  await assert.rejects(promoteMacRelease(dir,{...mac11,sha256:'pending'}),/Invalid/);
  assert.deepEqual(await readdir(dir),[]);
  await promoteMacRelease(dir,mac11);
  const before = await readFile(file,'utf8');
  assert.deepEqual(await promoteMacRelease(dir,mac11),mac11);
  assert.equal(await readFile(file,'utf8'),before);
  await assert.rejects(promoteMacRelease(dir,{...mac11,sha256:'d'.repeat(64)}),/advance together/);
  await assert.rejects(promoteMacRelease(dir,{...mac12,build:11}),/advance together/);
  assert.equal(await readFile(file,'utf8'),before);
  await promoteMacRelease(dir,mac12);
  await assert.rejects(promoteMacRelease(dir,mac11),/advance together/);
  assert.deepEqual(JSON.parse(await readFile(file,'utf8')),mac12);
  assert.deepEqual(await readdir(dir),['macos-release.json']);
});
