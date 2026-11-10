import test from 'node:test';
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {readFile} from 'node:fs/promises';

const source=await readFile(new URL('../tools/platform-typography.mjs',import.meta.url),'utf8');
const start=source.indexOf('    child=spawn('),end=source.indexOf('    const active=await until(',start);
assert.ok(start>=0&&end>start);

test('owned desktop startup retains bounded stderr and process failure facts before CDP exists',()=>{
  const child=new EventEmitter();child.stderr=new EventEmitter();child.pid=4321;child.exitCode=child.signalCode=null;
  const receipt={},failures=[];
  new Function('spawn','executable','browserProfile','receipt','failures','let child;'+source.slice(start,end))(()=>child,'C:/Chrome/chrome.exe','D:/runner/owned-profile',receipt,failures);
  assert.ok(receipt.desktopLaunch,'owned startup must retain diagnostics even when DevToolsActivePort never appears');
  assert.equal(receipt.desktopLaunch.pid,4321);
  assert.equal(receipt.desktopLaunch.executable,'C:/Chrome/chrome.exe');
  assert.equal(receipt.desktopLaunch.profile,'D:/runner/owned-profile');
  const stderr='x'.repeat(21000)+'owned startup failure';child.stderr.emit('data',Buffer.from(stderr));
  assert.equal(receipt.desktopLaunch.stderrTail,stderr.slice(-20000),'diagnostic capture must remain bounded and retain the newest failure');
  child.emit('error',Error('owned spawn error'));
  assert.equal(receipt.desktopLaunch.spawnError,'owned spawn error');assert.deepEqual(failures,['owned spawn error']);
  child.emit('exit',13,null);
  assert.equal(receipt.desktopLaunch.exitCode,13);assert.equal(receipt.desktopLaunch.signalCode,null);
  assert.equal(receipt.checks,undefined,'startup facts are never font or page acceptance');
});
