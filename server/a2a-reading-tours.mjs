import {AGENT_DATA_BYTES, AGENT_EVIDENCE_CHAPTERS, AGENT_EVIDENCE_PER_CHAPTER, validateAgentReadInput} from './scoped-agent-reading.mjs';

export const stableReadingId = value => typeof value === 'string' && /^[A-Za-z0-9_.:-]{1,128}$/.test(value);
const bookId = value => stableReadingId(value) && /^[A-Za-z0-9_-]+$/.test(value);
const object = value => value && typeof value === 'object' && !Array.isArray(value);
const matchesFields = (value, keys) => object(value) && Object.keys(value).every(key => keys.includes(key));
export const readingError = (status, message) => Object.assign(new Error(message), {status});
const denied = () => readingError(403, '所选书籍或章节不在这次授权范围内，或授权已失效。');
const stale = () => readingError(409, 'Leafhour 资料已更新，请重新运行这次回顾。');
const MAX_PAGES = 24;
const MAX_BOOKS = 8;
const MAX_CHAPTERS = 24;
const tourNames = ['catalog', 'notes', 'recap', 'evidence', 'chapter', 'reflections'];
const noteKinds = ['comment', 'question'];
const label = value => typeof value === 'string' ? value : value?.zh || value?.en || '';
const normalized = value => value.normalize('NFKC').toLowerCase().replace(/\s+/gu, ' ').trim();
const readable = (value, limit) => typeof value === 'string' ? Array.from(value).slice(0, limit).join('') : '';
const distinct = values => [...new Set(values)];
const validAlias = text => typeof text === 'string' && !!text.trim() && text.length <= 160;
const markdown = text => text.replace(/[\r\n]+/gu, ' ').replace(/[\\`*_{}\[\]<>~|!&]/gu, '\\$&');

export function validateReadingScopes(books) {
  if (!Array.isArray(books) || !books.length || books.length > MAX_BOOKS) throw Error('Configure 1–8 Leafhour book grants.');
  const used = new Set();
  return books.map(scope => {
    if (!matchesFields(scope, ['bookId', 'token', 'chapterIds', 'aliases']) || !bookId(scope.bookId) || used.has(scope.bookId) ||
        typeof scope.token !== 'string' || !/^[A-Za-z0-9_-]{43}$/.test(scope.token) ||
        (scope.chapterIds !== undefined && (!Array.isArray(scope.chapterIds) || !scope.chapterIds.length || scope.chapterIds.length > MAX_CHAPTERS || !scope.chapterIds.every(stableReadingId))) ||
        (scope.aliases !== undefined && (!Array.isArray(scope.aliases) || scope.aliases.length > 8 || !scope.aliases.every(validAlias)))) {
      throw Error('Invalid Leafhour book grant, chapter scope or alias.');
    }
    used.add(scope.bookId);
    return {bookId: scope.bookId, token: scope.token, chapterIds: scope.chapterIds && new Set(scope.chapterIds), aliases: scope.aliases || []};
  });
}

async function responseBody(response) {
  const chunks = [];
  let size = 0;
  for await (const chunk of response.body || []) {
    size += chunk.byteLength;
    if (size > AGENT_DATA_BYTES) throw readingError(502, 'Leafhour 返回的资料超出单页上限。');
    chunks.push(chunk);
  }
  try { return JSON.parse(Buffer.concat(chunks).toString('utf8')); }
  catch { throw readingError(502, 'Leafhour 返回了无法读取的资料。'); }
}

export function createReadingTours({origin, scopes}) {
  const allowed = new Map(scopes.map(scope => [scope.bookId, scope]));

  async function get(scope, action, args, signal) {
    const url = new URL('/api/agent/' + action, origin);
    for (const [key, value] of Object.entries({bookId: scope.bookId, ...args})) url.searchParams.set(key, String(value));
    const requestSignal = AbortSignal.any([signal, AbortSignal.timeout(5000)]);
    try {
      const response = await fetch(url, {redirect: 'error', signal: requestSignal, headers: {Authorization: `Bearer ${scope.token}`, Accept: 'application/json'}});
      if (!response.ok) {
        await response.body?.cancel();
        if ([401, 403, 404].includes(response.status)) throw denied();
        if (response.status === 409) throw stale();
        throw readingError(502, 'Leafhour 暂时无法读取这项资料。');
      }
      const page = await responseBody(response);
      const field = {evidence: 'groups', chapter: 'passages', manifest: 'chapters', notes: 'records', reflections: 'results'}[action];
      if (page?.bookId !== scope.bookId || typeof page.contentVersion !== 'string' || !page.contentVersion ||
          typeof page.snapshot !== 'string' || !/^[a-f0-9]{64}$/.test(page.snapshot) || !Array.isArray(page[field]) ||
          (args.contentVersion && args.contentVersion !== page.contentVersion) || (args.snapshot && args.snapshot !== page.snapshot)) throw stale();
      return page;
    } catch (error) {
      if (error.status) throw error;
      throw readingError(502, '暂时连不上 Leafhour，请稍后再试。');
    }
  }

  async function pages(scope, action, signal, contentVersion) {
    let args = {limit: 20, ...(contentVersion && {contentVersion})};
    const items = [];
    let page;
    for (let count = 0; count < MAX_PAGES; count++) {
      page = await get(scope, action, args, signal);
      items.push(...(action === 'manifest' ? page.chapters : page.records));
      if (!page.nextCursor) return {page, items, complete: true};
      const next = page.nextCursor;
      if (!Number.isSafeInteger(next.offset) || next.offset <= (args.offset || 0) || next.contentVersion !== page.contentVersion || next.snapshot !== page.snapshot) throw stale();
      args = {limit: 20, offset: next.offset, contentVersion: next.contentVersion, snapshot: next.snapshot};
    }
    return {page, items, complete: false};
  }

  async function manifest(scope, signal) {
    const {page, items, complete} = await pages(scope, 'manifest', signal);
    const chapters = items.filter(chapter => stableReadingId(chapter?.id) && (!scope.chapterIds || scope.chapterIds.has(chapter.id)))
      .map(chapter => ({chapterId: chapter.id, number: chapter.number, title: readable(label(chapter.title), 180), startPassageId: chapter.startPassageId,
        aliases: distinct([chapter.id, label(chapter.title), chapter.title?.en, chapter.title?.zh].filter(validAlias))}));
    const title = readable(label(page.title), 180) || scope.bookId;
    return {bookId: scope.bookId, title, contentVersion: page.contentVersion, snapshot: page.snapshot,
      aliases: distinct([scope.bookId, title, page.title?.en, page.title?.zh, ...scope.aliases].filter(validAlias)), chapters, complete};
  }

  function sourceURL(book, passageId) {
    return new URL('/read?' + new URLSearchParams({book: book.bookId, passage: passageId, contentVersion: book.contentVersion, layer: 'original'}), origin).href;
  }

  async function execute(input, signal) {
    const command = input.data === undefined ? textCommand(input.text) : structuredCommand(input.data);
    const named = command.books?.map(item => {
      const scope = allowed.get(item.bookId);
      if (!scope || item.chapterIds?.some(id => scope.chapterIds && !scope.chapterIds.has(id))) throw denied();
      return scope;
    });
    const chosen = named || scopes;
    const loaded = await Promise.allSettled(chosen.map(scope => manifest(scope, signal)));
    const books = loaded.flatMap(row => row.status === 'fulfilled' ? [row.value] : []);
    if (named && books.length !== chosen.length) throw loaded.find(row => row.status === 'rejected').reason;
    if (!books.length) throw loaded[0].reason;
    const unavailableBooks = loaded.length - books.length;
    const selection = named ? books.map((book, index) => ({book, chapters: selectChapters(book, command.books[index].chapterIds, {inputOrder: command.tour === 'evidence'})})) : selectTextBooks(command, books);
    if (!selection) return {clarification: '请用《书名》指定要回顾的书籍。也可以先问「我可以查哪些书和章节？」。'};
    const proofs = [];
    const projectChapter = (book, chapter) => ({chapterId: chapter.chapterId, number: chapter.number, title: chapter.title,
      ...(stableReadingId(chapter.startPassageId) && {url: sourceURL(book, chapter.startPassageId)})});
    const projectBook = (book, chapters, chapterCount) => ({
      bookId: book.bookId, title: book.title, contentVersion: book.contentVersion,
      chapters: chapters.map(chapter => projectChapter(book, chapter)), chapterCount
    });
    for (const {book} of selection) proofs.push({bookId: book.bookId, action: 'manifest', snapshot: book.snapshot, contentVersion: book.contentVersion});
    if(command.tour==='reflections'){
      // The gateway may narrow a grant to chapters. Never expose a book-wide
      // reflection through such a grant, including in previews or proofs.
      if(chosen.some(scope=>scope.chapterIds)||command.books.some(book=>book.chapterIds))throw denied();
      const rows=await Promise.all(selection.map(async({book})=>{
        const args={limit:command.limit,...(command.query&&{query:command.query}),...command.cursor};
        if(args.contentVersion&&args.contentVersion!==book.contentVersion)throw stale();
        const page=await get(allowed.get(book.bookId),'reflections',{...args,contentVersion:book.contentVersion},signal);
        if(page.results.some(part=>part.bookId!==book.bookId||!['user','agent','saved-context'].includes(part.origin)))throw stale();
        return {bookId:book.bookId,title:book.title,inMyShelf:page.inMyShelf,results:page.results,nextCursor:page.nextCursor,proof:{bookId:book.bookId,action:'reflections',snapshot:page.snapshot,contentVersion:book.contentVersion,args}};
      }));
      for(const row of rows){proofs.push(row.proof);delete row.proof;}
      rows.sort((a,b)=>Number(b.inMyShelf)-Number(a.inMyShelf));
      const text=rows.map(row=>[markdown(row.title),...row.results.map(part=>'- '+part.origin+' · '+markdown(readable(part.text,180)))].join('\n')).join('\n\n');
      return {text,data:{tour:'reflections',books:rows},proofs};
    }
    if (command.tour === 'chapter') {
      const [{book, chapters: [chapter]}] = selection;
      const {contentVersion, snapshot, ...position} = command.cursor || {};
      const args = {...position, chapterId: chapter.chapterId, limit: command.limit};
      const page = await get(allowed.get(book.bookId), 'chapter',
        {...args, contentVersion: contentVersion || book.contentVersion, ...(snapshot && {snapshot})}, signal);
      if (page.chapterId !== chapter.chapterId) throw stale();
      const data = chapterArtifact(book, chapter, page, args, passageId => sourceURL(book, passageId));
      proofs.push({bookId: book.bookId, action: 'chapter', contentVersion: page.contentVersion, snapshot: page.snapshot, args});
      const text = [`**${markdown(book.title)} · ${markdown(data.chapterTitle)}**`, ...data.passages.map(passage=>
        `- ${markdown(readable(passage.original, 180) || '段落资料')} [打开原文](${passage.citation.url})`),
        ...(data.nextCursor ? ['本章还有下一页。'] : [])].join('\n');
      return {text, data, proofs};
    }
    if (command.tour === 'evidence') {
      if (selection.length !== 1) throw readingError(400, '请选择一本书及明确的章节。');
      const [{book, chapters}] = selection;
      if (!chapters.length || chapters.length > AGENT_EVIDENCE_CHAPTERS) throw readingError(400, '请指定一至六章。');
      const chapterIds = chapters.map(chapter => chapter.chapterId);
      const args = {chapterIds, limit: command.limit, ...(command.query !== undefined && {query: command.query})};
      validateAgentReadInput('evidence', {bookId: book.bookId, ...args});
      const page = await get(allowed.get(book.bookId), 'evidence', {...args, contentVersion: book.contentVersion}, signal);
      const data = evidenceArtifact(book, chapters, page, args, passageId => sourceURL(book, passageId));
      proofs.push({bookId: book.bookId, action: 'evidence', snapshot: page.snapshot, contentVersion: book.contentVersion, args});
      return {text: evidenceMarkdown(data), data, proofs};
    }
    if (command.catalog) {
      const outputBooks = selection.map(({book, chapters}) => projectBook(book, chapters.slice(0, MAX_CHAPTERS), chapters.length));
      const text = ['**Leafhour 可查书籍与章节**', ...outputBooks.flatMap(book => [`\n**${markdown(book.title)}**`,
        ...book.chapters.map(chapter => `- ${chapter.url ? `[${chapterLabel(chapter)}](${chapter.url})` : chapterLabel(chapter)}`),
        ...(book.chapterCount > book.chapters.length ? [`- 共 ${book.chapterCount} 个可查章节，可直接指定章节编号或标题。`] : [])]),
        ...(unavailableBooks || selection.some(({book}) => !book.complete) ? ['\n部分书籍或目录暂不可用。'] : [])].join('\n');
      return {text, data: {tour: 'catalog', books: outputBooks, complete: !unavailableBooks && selection.every(({book}) => book.complete)}, proofs};
    }
    const rows = await Promise.all(selection.map(async ({book, chapters}) => {
      const {page, items, complete} = await pages(allowed.get(book.bookId), 'notes', signal, book.contentVersion);
      const chapterMap = new Map(chapters.map(chapter => [chapter.chapterId, chapter]));
      const notes = items.flatMap(row => {
        const cite = row?.citation;
        const chapter = chapterMap.get(cite?.chapterId);
        if (!chapter || cite.bookId !== book.bookId || cite.contentVersion !== book.contentVersion || cite.passageId !== row.passageId ||
            row.bookId !== book.bookId || row.contentVersion !== book.contentVersion || row.origin !== 'user' || !noteKinds.includes(row.type) ||
            !stableReadingId(row.passageId) || typeof row.id !== 'string' || typeof row.text !== 'string' || !row.text.trim() ||
            (command.kind && row.type !== command.kind) || (command.query && !normalized(row.text).includes(normalized(command.query)))) return [];
        return [{id: readable(row.id, 128), bookId: book.bookId, bookTitle: book.title, chapterId: chapter.chapterId, chapterTitle: chapterLabel(chapter, false),
          passageId: row.passageId, contentVersion: book.contentVersion, kind: row.type, text: readable(row.text, 700), truncated: Array.from(row.text).length > 700,
          updatedAt: Number.isFinite(Date.parse(row.updatedAt || row.createdAt)) ? new Date(row.updatedAt || row.createdAt).toISOString() : null,
          url: sourceURL(book, row.passageId)}];
      }).sort((a, b) => (b.updatedAt || '').localeCompare(a.updatedAt || '') || a.id.localeCompare(b.id));
      return {book, notes, complete, proof: {bookId: book.bookId, action: 'notes', snapshot: page.snapshot, contentVersion: book.contentVersion}};
    }));
    proofs.push(...rows.map(row => row.proof));
    const complete = !unavailableBooks && rows.every(row => row.complete && row.book.complete);
    const selectedNotes = [];
    for (let index = 0; selectedNotes.length < command.limit && rows.some(row => index < row.notes.length); index++) {
      for (const row of rows) if (index < row.notes.length && selectedNotes.length < command.limit) selectedNotes.push(row.notes[index]);
    }
    const total = rows.reduce((count, row) => count + row.notes.length, 0);
    const outputBooks = selection.map(({book, chapters}) => {
      const represented = new Set(selectedNotes.filter(note => note.bookId === book.bookId).map(note => note.chapterId));
      const displayed = chapters.length <= MAX_CHAPTERS ? chapters : chapters.filter(chapter => represented.has(chapter.chapterId));
      return projectBook(book, displayed, chapters.length);
    });
    const data = {tour: command.tour, books: outputBooks, notes: selectedNotes, scannedMatches: total, complete, hasMore: total > selectedNotes.length || !complete};
    return {text: recapMarkdown(data, command.query), data, proofs};
  }

  async function verify(proofs, signal) {
    await Promise.all(proofs.map(proof => get(allowed.get(proof.bookId), proof.action,
      {contentVersion: proof.contentVersion, snapshot: proof.snapshot, limit: 1, ...proof.args}, signal)));
  }

  return {execute, verify};
}

function structuredCommand(input) {
  if (!matchesFields(input, ['tour', 'books', 'limit', 'query', 'kind', 'cursor']) || !tourNames.includes(input.tour) ||
      (input.limit !== undefined && (!Number.isInteger(input.limit) || input.limit < 1 || input.limit > 12)) ||
      (input.query !== undefined && !validAlias(input.query)) || (input.kind !== undefined && !noteKinds.includes(input.kind)) ||
      (input.books !== undefined && (!Array.isArray(input.books) || !input.books.length || input.books.length > MAX_BOOKS || input.books.some(item =>
        !matchesFields(item, ['bookId', 'chapterIds']) || !bookId(item.bookId) || (item.chapterIds !== undefined &&
          (!Array.isArray(item.chapterIds) || !item.chapterIds.length || item.chapterIds.length > MAX_CHAPTERS || !item.chapterIds.every(stableReadingId)))) ||
        new Set(input.books.map(item => item.bookId)).size !== input.books.length)) || (!input.books && input.tour !== 'catalog')) {
    throw readingError(400, '请提供有效的阅读路线、书籍与章节。');
  }
  if(input.tour==='reflections'){
    const cursor=input.cursor;
    if(input.kind!==undefined||input.books.some(book=>book.chapterIds)||cursor!==undefined&&(
       input.books.length!==1||!matchesFields(cursor,['bookId','query','snapshot','limit','offset','contentVersion'])||
       cursor.bookId!==input.books[0].bookId||cursor.query!==input.query||!Number.isSafeInteger(cursor.offset)||cursor.offset<1||
       !Number.isSafeInteger(cursor.limit)||cursor.limit<1||cursor.limit>12||typeof cursor.snapshot!=='string'||!/^[a-f0-9]{64}$/.test(cursor.snapshot)||
       typeof cursor.contentVersion!=='string'||!cursor.contentVersion))throw readingError(400,'Invalid reflection request');
    return {...input,limit:input.limit??6};
  }
  if (input.tour === 'chapter') {
    const [{bookId, chapterIds}] = input.books;
    if (input.books.length !== 1 || chapterIds?.length !== 1 || input.query !== undefined || input.kind !== undefined ||
      (input.cursor !== undefined && (!matchesFields(input.cursor, ['chapterId', 'contentVersion', 'snapshot', 'offset', 'passageId', 'layer', 'charOffset', 'limit']) ||
        input.cursor.chapterId !== chapterIds[0] || !input.cursor.contentVersion || !input.cursor.snapshot ||
        input.cursor.offset === undefined && input.cursor.charOffset === undefined ||
        input.cursor.limit !== undefined && (input.cursor.limit > 12 || input.limit !== undefined && input.limit !== input.cursor.limit)))) {
      throw readingError(400, '章节读取需要一本书、一个授权章节及该章节的原样分页游标。');
    }
    validateAgentReadInput('chapter', {...input.cursor, bookId, chapterId: chapterIds[0]});
    return {...input, catalog: false, limit: input.cursor?.limit ?? input.limit ?? 6};
  }
  if (input.cursor !== undefined) throw readingError(400, '分页游标仅用于章节读取。');
  if (input.tour === 'evidence' && (input.books.length !== 1 || !input.books[0].chapterIds?.length ||
    input.books[0].chapterIds.length > AGENT_EVIDENCE_CHAPTERS || new Set(input.books[0].chapterIds).size !== input.books[0].chapterIds.length ||
    input.kind !== undefined || input.limit > AGENT_EVIDENCE_PER_CHAPTER)) {
    throw readingError(400, '原文证据任务需要一本书及一至六个不同章节，每章最多两段。');
  }
  return {...input, text: '', quoted: [], catalog: input.tour === 'catalog',
    limit: input.limit ?? (input.tour === 'evidence' ? AGENT_EVIDENCE_PER_CHAPTER : 6)};
}

function textCommand(text) {
  const keyword = text.match(/(?:关键词|搜索词|keyword)\s*[:：]\s*(?:“([^”]+)”|"([^"]+)"|'([^']+)'|([^，,。！？!?;；\n]+))/iu);
  const query = keyword ? (keyword[1] || keyword[2] || keyword[3] || keyword[4]).trim() : undefined;
  if (keyword?.[4] && /《|第[^章]{1,24}章|\bchapters?\s+\d/iu.test(query)) {
    throw readingError(400, '请用引号标明关键词，或用逗号把书章范围和关键词分开。');
  }
  const scopeText = keyword ? text.slice(0, keyword.index) + ' ' + text.slice(keyword.index + keyword[0].length) : text;
  const quoted = [...scopeText.matchAll(/《([^》]+)》/gu)].map(match => match[1].trim());
  const catalog = /目录|哪些书|有哪些章节|可查.*书|list (?:my |available |authorized )?books|table of contents|\bcatalog\b/iu.test(scopeText);
  const notes = /笔记|问题|notes?|questions?/iu.test(scopeText);
  const count = Number(scopeText.match(/(?:最近|最新|前|last\s+|latest\s+)(\d{1,2})(?:\s*[条份则]|\s|$)/iu)?.[1]);
  const kind = /只(?:看|列|找).{0,6}问题|only questions/iu.test(scopeText) ? 'question' : undefined;
  const intent = scopeText.replace(/《[^》]+》/gu, '');
  const originalRequest = (/原文/u.test(intent) && /对照|比较|查找|查阅|查看|找|读|取/u.test(intent)) ||
    /(?:find|compare|read)\s+(?:the\s+)?(?:original|source passages)/iu.test(intent);
  if (!catalog && originalRequest) {
    if (/笔记|\bnotes?\b/iu.test(intent)) throw readingError(400, '请分别指定原文查阅和笔记回顾。');
    return {tour: 'evidence', text: scopeText, quoted, query, limit: AGENT_EVIDENCE_PER_CHAPTER};
  }
  return {tour: catalog ? 'catalog' : notes && !/回顾|复习|总结|摘要|recap|summarize/iu.test(scopeText) ? 'notes' : 'recap',
    text: scopeText, quoted, catalog, limit: count > 0 ? Math.min(count, 12) : 6, query, kind};
}

function matchBooks(text, books) {
  const haystack = normalized(text);
  const hits = books.flatMap(book => book.aliases.map(alias => {
    const name = normalized(alias);
    if (/^[a-z\d]$/u.test(name)) return null;
    const escaped = name.replace(/[.*+?^${}()|[\]\\]/gu, '\\$&');
    const pattern = /^[a-z\d_]/u.test(name) ? new RegExp(`(?<![a-z0-9_])${escaped}(?![a-z0-9_])`, 'gu') : new RegExp(escaped, 'gu');
    return [...haystack.matchAll(pattern)].map(match => ({book, start: match.index, end: match.index + name.length}));
  }).filter(Boolean).flat());
  return hits.filter(hit => !hits.some(other => other.start <= hit.start && other.end >= hit.end && other.end - other.start > hit.end - hit.start))
    .sort((a, b) => a.start - b.start || b.end - a.end)
    .filter((hit, index, all) => all.findIndex(other => other.book.bookId === hit.book.bookId) === index);
}

function chapterLabel(chapter, escape = true) {
  const title = escape ? markdown(chapter.title) : chapter.title;
  return chapter.number !== null && chapter.number !== undefined ? `第 ${chapter.number} 章${title ? ` · ${title}` : ''}` : title || chapter.chapterId;
}

function chapterNumber(value) {
  if (/^\d+$/u.test(value)) return Number.isSafeInteger(Number(value)) ? Number(value) : -1;
  const digits = '零一二三四五六七八九';
  const units = {十: 10, 百: 100, 千: 1000};
  const converted = value.replace(/两/gu, '二').replace(/〇/gu, '零');
  if ([...converted].every(char => digits.includes(char))) return Number([...converted].map(char => digits.indexOf(char)).join(''));
  const match = converted.match(/^(?:([一二三四五六七八九])千)?(?:零?([一二三四五六七八九])百)?(?:零?([一二三四五六七八九]?)十)?(?:零?([一二三四五六七八九]))?$/u);
  if (!match || !converted) return -1;
  let total = 0;
  for (const [index, unit] of ['千', '百', '十'].entries()) {
    const digit = match[index + 1];
    if (digit !== undefined) total += units[unit] * (digit ? digits.indexOf(digit) : 1);
  }
  return total + (match[4] ? digits.indexOf(match[4]) : 0);
}

const chapterOrdinal = '[0-9〇零一二三四五六七八九十百千两]+';
const chineseChapters = new RegExp(`第\\s*(${chapterOrdinal}(?:\\s*[、和及,至到~–-]\\s*第?\\s*${chapterOrdinal})*)\\s*章`, 'gu');

function chapterReferences(text, book) {
  const normalizedText = normalized(text);
  const numbers = [...normalizedText.matchAll(/\bchapters?\s+(\d+)\b/gu)].map(match => Number(match[1]));
  for (const [, expression] of normalizedText.matchAll(chineseChapters)) {
    const range = expression.split(/[至到~–-]/u);
    const values = expression.split(/[、和及,至到~–-]/u).map(value => chapterNumber(value.replace(/第/gu, '').trim()));
    if (range.length === 1) numbers.push(...values);
    else if (range.length === 2 && values.length === 2 && values[0] >= 0 && values[1] >= values[0] && values[1] - values[0] < MAX_CHAPTERS) {
      for (let number = values[0]; number <= values[1]; number++) numbers.push(number);
    } else throw readingError(400, '请明确列出章号，或一次选择不超过 24 章的连续范围。');
  }
  const hits = matchBooks(text, book.chapters.map(chapter => ({bookId: chapter.chapterId, aliases: chapter.aliases})));
  if (!numbers.length && !hits.length && /第\s*[^章，,。:：!?？！]{1,24}章|(?:这一|本|那一)章/u.test(normalizedText)) {
    throw readingError(400, '请提供明确的章号、章节标题或章节 ID。');
  }
  if (hits.some((hit, index) => index && hits[index - 1].start === hit.start)) throw readingError(400, '有重名章节，请提供章号或章节 ID。');
  const exact = hits.map(({book}) => book.bookId);
  for (const number of numbers) {
    const matches = book.chapters.filter(chapter => Number(chapter.number) === number && chapter.number !== null);
    if (!matches.length) throw denied();
    if (matches.length > 1 && !matches.some(chapter => exact.includes(chapter.chapterId))) throw readingError(400, '有多个同编号章节，请同时提供章节标题。');
    exact.push(...matches.filter(chapter => matches.length === 1 || exact.includes(chapter.chapterId)).map(chapter => chapter.chapterId));
  }
  return distinct(exact);
}

function selectChapters(book, ids, {inputOrder = false} = {}) {
  if (!ids?.length) return book.chapters;
  const selected = new Set(ids);
  const chapters = book.chapters.filter(chapter => selected.has(chapter.chapterId));
  if (chapters.length !== selected.size) throw denied();
  return inputOrder ? ids.map(id => chapters.find(chapter => chapter.chapterId === id)) : chapters;
}

function selectTextBooks(command, books) {
  const text = normalized(command.text);
  const hits = matchBooks(text, books);
  const select = (book, idText) => {
    const ids = chapterReferences(idText, book);
    if (command.tour === 'evidence' && !ids.length) throw readingError(400, '请指定要查阅的章号、章节标题或章节 ID。');
    return {book, chapters: selectChapters(book, ids, {inputOrder: command.tour === 'evidence'})};
  };
  for (const name of command.quoted) {
    const matches = books.filter(book => book.aliases.some(alias => normalized(alias) === normalized(name)));
    if (!matches.length) throw denied();
    if (matches.length > 1) return null;
  }
  if (hits.some((hit, index) => index > 0 && hits[index - 1].start === hit.start)) return null;
  if (!hits.length) {
    if (!command.catalog && !/所有(?:授权)?书|全部(?:授权)?书|跨书|all books|across (?:my |the )?books/iu.test(text)) return null;
    return books.map(book => select(book, text));
  }
  if (hits.length === 1) return hits.map(({book}) => select(book, text));
  const prefix = text.slice(0, hits[0].start);
  const parsed = hits.map((hit, index) => ({book: hit.book, before: prefix, segment: text.slice(hit.end, hits[index + 1]?.start)}));
  const hasEarlySelection = parsed.slice(0, -1).some(({segment}) => [...segment.matchAll(chineseChapters)].length || /\bchapters?\s+\d+/u.test(segment) || books.some(book => book.chapters.some(chapter => chapter.title && segment.includes(normalized(chapter.title)))));
  return parsed.map(({book, before, segment}) => select(book, before + ' ' + (hasEarlySelection ? segment : parsed.at(-1).segment)));
}

function chapterArtifact(book, chapter, page, args, link) {
  const passages = page.passages.map(value => {
    const ref = value?.citation;
    if (!stableReadingId(value?.id) || value.chapterId !== chapter.chapterId || ref?.passageId !== value.id ||
        ref.bookId !== book.bookId || ref.chapterId !== chapter.chapterId || ref.contentVersion !== book.contentVersion) throw stale();
    return {id: value.id, original: value.original, translations: value.translations, translationStatus: value.translationStatus,
      ranges: value.ranges, citation: {bookId: book.bookId, chapterId: chapter.chapterId, passageId: value.id,
        contentVersion: book.contentVersion, layer: 'original', url: link(value.id)}};
  });
  const nextCursor = page.nextCursor ?? (Number.isSafeInteger(page.nextOffset) && page.nextOffset >= 0
    ? {chapterId: chapter.chapterId, offset: page.nextOffset, contentVersion: page.contentVersion, snapshot: page.snapshot, limit: args.limit}
    : null);
  if (nextCursor && (nextCursor.chapterId !== chapter.chapterId || nextCursor.contentVersion !== page.contentVersion ||
      nextCursor.snapshot !== page.snapshot || nextCursor.limit !== args.limit)) throw stale();
  return {tour: 'chapter', bookId: book.bookId, chapterId: chapter.chapterId, chapterTitle: chapterLabel(chapter, false),
    contentVersion: page.contentVersion, snapshot: page.snapshot, passages, nextCursor};
}

function evidenceArtifact(book, chapters, page, args, link) {
  const query = args.query?.trim() ?? null;
  if (page.query !== query || page.mode !== (query ? 'keyword' : 'opening') || page.groups.length !== chapters.length) throw stale();
  const groups = chapters.map((chapter, index) => {
    const group = page.groups[index];
    if (group?.chapterId !== chapter.chapterId || !['found', 'no_match', 'no_text'].includes(group.status) ||
        !Array.isArray(group.evidence) || group.evidence.length > args.limit || typeof group.hasMore !== 'boolean' ||
        (group.status === 'found') !== Boolean(group.evidence.length)) throw stale();
    const evidence = group.evidence.map(item => {
      const {citation: ref, text, range} = item || {};
      if (ref?.bookId !== book.bookId || ref.chapterId !== chapter.chapterId || !stableReadingId(ref.passageId) ||
          ref.contentVersion !== book.contentVersion || ref.layer !== 'original' || typeof text !== 'string' || !text.isWellFormed() ||
          range?.unit !== 'unicode-code-points' || ![range.charOffset, range.charEnd, range.totalChars].every(Number.isSafeInteger) ||
          range.charOffset < 0 || range.charEnd > range.totalChars || range.charEnd - range.charOffset !== Array.from(text).length || !text.trim()) throw stale();
      return {text, range: {charOffset: range.charOffset, charEnd: range.charEnd, totalChars: range.totalChars, unit: range.unit},
        citation: {bookId: book.bookId, chapterId: chapter.chapterId, passageId: ref.passageId, contentVersion: book.contentVersion,
          layer: 'original', url: link(ref.passageId)}};
    });
    return {chapterId: chapter.chapterId, title: chapterLabel(chapter, false), status: group.status, hasMore: group.hasMore, evidence};
  });
  return {tour: 'evidence', bookId: book.bookId, title: book.title, contentVersion: book.contentVersion, mode: page.mode, query,
    groups, missingChapterIds: groups.filter(group => group.status !== 'found').map(group => group.chapterId)};
}

function evidenceMarkdown(data) {
  const lines = [`**${markdown(data.title)} · 原文片段**`, data.mode === 'opening' ? '以下是各章开头片段。' : `关键词 ${markdown(data.query)}`];
  for (const group of data.groups) {
    lines.push(`\n**${markdown(group.title)}**`);
    if (!group.evidence.length) lines.push(group.status === 'no_match' ? '本章未找到该关键词。' : '本章无可检索的原文。');
    for (const item of group.evidence) lines.push(`- ${markdown(item.text)} [打开原文](${item.citation.url})`);
    if (group.hasMore) lines.push('本章还有其他符合条件的片段。');
  }
  return lines.join('\n');
}

function recapMarkdown(data, query) {
  const lines = [`**${data.tour === 'recap' ? 'Leafhour 阅读回顾' : 'Leafhour 笔记'}**${query ? ` · ${markdown(query)}` : ''}`];
  for (const book of data.books) {
    lines.push(`\n**${markdown(book.title)}**`);
    if (book.chapters.length && book.chapters.length <= 4) lines.push('章节 · ' + book.chapters.map(chapter => chapterLabel(chapter)).join('、'));
    const notes = data.notes.filter(note => note.bookId === book.bookId);
    if (!notes.length) lines.push(data.scannedMatches > 0 && data.hasMore ? '这次结果未列出该书的笔记。' : '在本次读取范围里没有找到匹配的笔记。');
    for (const kind of noteKinds) {
      const matching = notes.filter(note => note.kind === kind);
      if (matching.length) lines.push(kind === 'comment' ? '你的笔记' : '你的问题', ...matching.map(note => `- ${markdown(note.text)}${note.truncated ? '…' : ''} · [${markdown(note.chapterTitle)} ↗](${note.url})`));
    }
  }
  if (data.scannedMatches > data.notes.length) lines.push(`\n已列出 ${data.notes.length} 条，本次扫描匹配 ${data.scannedMatches} 条。可指定更窄的章节或关键词。`);
  if (!data.complete) lines.push('\n本次读取达到分页上限或部分书籍不可用，结果可能不完整。');
  return lines.join('\n');
}
