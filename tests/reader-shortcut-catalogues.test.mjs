import test from 'node:test';
import assert from 'node:assert/strict';
import {catalogueModule} from '../tools/build-vercel.mjs';
import {homeLocales} from '../app/home-locale.mjs';

test('offline reading shortcuts and all locale entries survive catalogue compaction', async () => {
  for (const {code} of homeLocales) {
    const {default: original} = await import('../app/ui-catalogs/' + code + '.mjs');
    const source = catalogueModule(original);
    const {default: compiled} = await import('data:text/javascript;base64,' + Buffer.from(source).toString('base64'));
    assert.ok(compiled['reader.keys.title']);
    assert.ok(Object.isFrozen(compiled));
    assert.deepEqual(Object.entries(compiled), Object.entries(original), code);
    assert.ok(Buffer.byteLength(source) <= 200 * 1024, code);
  }
});
