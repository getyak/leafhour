import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { applyCatalogChapters } from '../../server/catalog-chapters.mjs';
import { extractDocument, makeBook, digest } from '../../server/document-import.mjs';

const catalog = fileURLToPath(new URL('../../catalog/', import.meta.url));
const destination = process.argv[2];
if (!destination) throw new Error('Pass the application resource directory.');
await mkdir(destination, { recursive: true });
const entries = JSON.parse(await readFile(join(catalog, 'manifest.json'), 'utf8'));
for (const name of ['alice', 'meditations', 'walden']) {
  const entry = entries.find(item => item.id === 'gutenberg-' + name);
  const bytes = await readFile(join(catalog, entry.file));
  const extracted = await extractDocument({ filename: entry.file, bytes, textStructure: false });
  const wrapper = extracted.pages[0].text.match(/\*\*\* START OF THE PROJECT GUTENBERG EBOOK[^\n]*\*\*\*([\s\S]*?)\*\*\* END OF THE PROJECT GUTENBERG EBOOK/);
  if (!wrapper || digest(bytes) !== entry.audioSharing.sourceSha256) throw new Error('Unexpected Gutenberg edition: ' + name);
  extracted.pages[0].text = wrapper[1].trim();
  const book = applyCatalogChapters(makeBook({
    bookId: entry.id, filename: entry.file, sourceHash: digest(bytes), extracted,
    title: entry.originalTitle, author: entry.author, visibility: 'public', sourceUrl: entry.sourceUrl
  }));
  if (!book.chapters?.some(chapter => chapter.kind === 'body')) throw new Error('Missing reviewed chapters for ' + name);
  const chapters = book.chapters.map((chapter, index) => {
    const rows = book.sections[index].paragraphs;
    const prose = rows.map(row => row.original);
    return ['# ' + chapter.title.en, ...prose].join('\n\n');
  });
  const notice = ['# Source and license', entry.edition, entry.scopeNote, entry.sourceUrl, 'Project Gutenberg license and credits are included in the bundled original ' + entry.file + '.'].join('\n\n');
  const markdown = [...chapters, notice].join('\n\n') + '\n';
  const resource = join(destination, 'leafhour-classic-' + name);
  const published = JSON.parse(await readFile(join(catalog, 'translations', entry.id + '.zh.json'), 'utf8'));
  const publishedRows = published.bookId === entry.id && published.contentVersion === book.contentVersion &&
    published.language === 'zh' && published.license === 'CC0-1.0'
    ? Object.fromEntries(published.passages.map(row => [row.id, row.translations])) : {};
  await writeFile(resource + '.md', markdown);
  await writeFile(resource + '.audio.json', JSON.stringify({
    localSourceVersion: 'sha256-' + digest(markdown),
    bookID: entry.id,
    contentVersion: book.contentVersion,
    sourceFormat: book.source.format,
    chapters: book.chapters.map((chapter, index) => ({
      id: chapter.id,
      title: chapter.title.en,
      titleTranslations: { zh: chapter.title.zh },
      passages: book.sections[index].paragraphs.map(row => ({ id: row.id, digest: digest(row.original) }))
    })),
    publishedChinese: publishedRows
  }));
}
