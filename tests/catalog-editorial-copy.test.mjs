import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import test from 'node:test';
import {catalogEditorialCopies, catalogEditorialCopy} from '../app/catalog-editorial-copy.mjs';

const catalog = JSON.parse(await readFile(new URL('../catalog/manifest.json', import.meta.url), 'utf8'));
const publicBook = id => ({bookId: id, visibility: 'public'});
const copy = (id, locale) => catalogEditorialCopy(publicBook(id), locale);

test('every public edition has English and Japanese editorial copy with exact source baselines', () => {
  assert.equal(catalog.length, 65);
  assert.deepEqual(Object.keys(catalogEditorialCopies).sort(), catalog.map(book => book.id).sort());
  for (const book of catalog) {
    for (const locale of ['en', 'ja']) {
      const localized = copy(book.id, locale);
      assert.deepEqual(Object.keys(localized).sort(), ['description', 'scopeNote', 'sourceDescription', 'sourceScopeNote']);
      assert.equal(localized.sourceDescription, book.description, `${book.id}: description baseline`);
      assert.equal(localized.sourceScopeNote, book.scopeNote, `${book.id}: scope baseline`);
      for (const field of ['description', 'scopeNote']) {
        assert.equal(typeof localized[field], 'string');
        assert.ok(localized[field].trim(), `${book.id}: ${locale}.${field} must be authored`);
        assert.notEqual(localized[field], book[field], `${book.id}: ${locale}.${field} must be localized`);
        if (locale === 'en') assert.doesNotMatch(localized[field], /\p{Script=Han}/u, `${book.id}: English ${field}`);
        else assert.match(localized[field], /[\p{Script=Hiragana}\p{Script=Katakana}]/u, `${book.id}: Japanese ${field}`);
      }
    }
  }
});

test('localization requires an explicitly public, known book and an English or Japanese locale', () => {
  for (const value of [null, undefined, {}, 'gutenberg-alice', {bookId: 'gutenberg-alice'}, {bookId: 'gutenberg-alice', visibility: 'private'}, {bookId: 'gutenberg-alice', visibility: 'unknown'}]) {
    assert.equal(catalogEditorialCopy(value, 'en'), null);
    assert.equal(catalogEditorialCopy(value, 'ja'), null);
  }
  for (const id of ['private-upload', 'unknown', '__proto__', 'constructor', '']) {
    assert.equal(copy(id, 'en'), null);
    assert.equal(copy(id, 'ja'), null);
  }
  for (const locale of ['zh', 'zh-Hans', 'zh-Hant', 'zh-CN', 'zh-TW', 'fr', 'de', 'und', '', undefined]) {
    assert.equal(copy('gutenberg-alice', locale), null);
  }
  assert.deepEqual(copy('gutenberg-alice', 'en-US'), copy('gutenberg-alice', 'en'));
  assert.deepEqual(copy('gutenberg-alice', 'ja-JP'), copy('gutenberg-alice', 'ja'));
  assert.deepEqual(catalogEditorialCopy({id: 'gutenberg-alice', visibility: 'public'}, 'en'), copy('gutenberg-alice', 'en'));
});

test('returned copy and source baselines leave personal, AI and custom fields untouched', () => {
  const source = catalog.find(book => book.id === 'gutenberg-alice');
  for (const description of ['My private description', 'An AI-generated introduction', `${source.description} custom`]) {
    const book = Object.freeze({bookId: source.id, visibility: 'public', description, scopeNote: 'My own edition note'});
    const localized = catalogEditorialCopy(book, 'en');
    assert.equal(book.description, description);
    assert.equal(book.scopeNote, 'My own edition note');
    assert.notEqual(book.description, localized.sourceDescription);
    assert.notEqual(book.scopeNote, localized.sourceScopeNote);
    assert.equal(localized.sourceDescription, source.description);
    assert.equal(localized.sourceScopeNote, source.scopeNote);
  }
  const localized = copy(source.id, 'en');
  localized.description = 'A caller’s temporary display value';
  assert.notEqual(copy(source.id, 'en').description, localized.description);
});

test('Meditations discloses Gutenberg editing, omitted apparatus and the non-facsimile status', () => {
  const en = copy('gutenberg-meditations', 'en').scopeNote;
  const ja = copy('gutenberg-meditations', 'ja').scopeNote;
  assert.match(en, /Meric Casaubon/);
  assert.match(en, /edited reading text/);
  assert.match(en, /omits.*translator’s notes.*parenthetical notes.*alternative renderings/);
  assert.match(en, /not a facsimile.*1634/);
  assert.match(ja, /Meric Casaubon/);
  assert.match(ja, /訳者注.*括弧内.*別訳.*省/);
  assert.match(ja, /1634.*影印ではありません/);
});

test('Zhuangzi preserves the misleading catalog title and author disclosure in both locales', () => {
  const en = copy('gutenberg-zhuangzi-zh', 'en').scopeNote;
  const ja = copy('gutenberg-zhuangzi-zh', 'ja').scopeNote;
  assert.match(en, /33 chapters in Classical Chinese/);
  assert.match(en, /mistakenly titles it Stories of Zhuangzi and credits Ye Song/);
  assert.match(en, /does not match.*bibliographic record/);
  assert.match(en, /not treated as the author/);
  assert.match(ja, /33 篇/);
  assert.match(ja, /誤って.*荘子の物語.*Ye Song/);
  assert.match(ja, /一致しません.*著者とはみなしません/);
});

test('Gita and Rubaiyat retain omissions and adaptation rather than claiming literal completeness', () => {
  const gitaEn = copy('gutenberg-bhagavad-gita', 'en').scopeNote;
  const gitaJa = copy('gutenberg-bhagavad-gita', 'ja').scopeNote;
  assert.match(gitaEn, /Edwin Arnold.*18 chapters/);
  assert.match(gitaEn, /explicitly omitted some verses/);
  assert.match(gitaEn, /not a complete literal translation of the Sanskrit/);
  assert.match(gitaJa, /一部の詩節を明示的に省/);
  assert.match(gitaJa, /全文の逐語訳ではありません/);
  assert.match(copy('gutenberg-rubaiyat', 'en').scopeNote, /first and fifth editions.*English adaptation/);
  assert.match(copy('gutenberg-rubaiyat', 'en').scopeNote, /not a word-for-word translation of the Persian/);
  assert.match(copy('gutenberg-rubaiyat', 'ja').scopeNote, /英語の翻案.*初版、第 5 版/);
  assert.match(copy('gutenberg-rubaiyat', 'ja').scopeNote, /ペルシア語の逐語訳ではありません/);
});

test('English Schopenhauer volume divisions are not attributed to the German original', () => {
  for (const number of [1, 2, 3]) {
    const en = copy(`gutenberg-world-will-idea-${number}`, 'en').scopeNote;
    const ja = copy(`gutenberg-world-will-idea-${number}`, 'ja').scopeNote;
    assert.match(en, /three volumes.*selected English translation, not the volume divisions of the German original/);
    assert.match(ja, /全 3 冊.*英訳版の分冊.*ドイツ語原著の巻数とはみなしません/);
    assert.match(en, /Plates are preserved.*original images/);
    assert.match(ja, /図版を保持.*原図/);
  }
  assert.match(copy('gutenberg-wisdom-of-life-1', 'en').scopeNote, /read with the second volume, Counsels and Maxims/);
  assert.match(copy('gutenberg-wisdom-of-life-1', 'ja').scopeNote, /下巻.*合わせて読む.*この1冊だけで作品全体を収録したものではありません/);
  assert.match(copy('gutenberg-wisdom-of-life-2', 'en').scopeNote, /not treated as two independent original works/);
  assert.match(copy('gutenberg-wisdom-of-life-2', 'ja').scopeNote, /独立した 2 つの原著とはみなしません/);
});

test('source uncertainty, incomplete selections and original placeholders remain disclosed', () => {
  assert.match(copy('gutenberg-epictetus-discourses-handbook', 'en').scopeNote, /66 selected discourses.*not labeled as the complete Discourses/);
  assert.match(copy('gutenberg-epictetus-discourses-handbook', 'ja').scopeNote, /選篇 66 篇.*全編とは表示しません/);
  assert.match(copy('gutenberg-dream-red-chamber-3', 'en').scopeNote, /final 40-chapter continuation is unknown.*not all attributed to Cao Xueqin/);
  assert.match(copy('gutenberg-dream-red-chamber-3', 'ja').scopeNote, /40回を書き継いだ作者は、この電子版では確認できていません.*すべてを曹雪芹の自筆とはみなしません/);
  for (const locale of ['en', 'ja']) {
    const odyssey = copy('gutenberg-odyssey', locale).scopeNote;
    assert.ok(odyssey.includes('{Greek}'));
    assert.ok(odyssey.includes('29[]'));
  }
  assert.match(copy('gutenberg-novum-organum', 'en').scopeNote, /Devey.*editor.*Wood.*no birth or death dates are invented/);
  assert.match(copy('gutenberg-novum-organum', 'ja').scopeNote, /Devey.*編者.*Wood.*生没年は推測で補っていません/);
  assert.match(copy('gutenberg-au-room-of-ones-own', 'en').scopeNote, /1929.*first publication, not.*particular print edition/);
  assert.match(copy('gutenberg-au-room-of-ones-own', 'ja').scopeNote, /1929.*初刊年.*特定の紙の版.*ではありません/);
});
