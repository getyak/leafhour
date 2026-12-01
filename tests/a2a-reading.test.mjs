import assert from 'node:assert/strict';
import {randomBytes, randomUUID} from 'node:crypto';
import http from 'node:http';
import test from 'node:test';

const token = () => randomBytes(32).toString('base64url');
const scopes = [
  {bookId: 'alice', chapterIds: ['ch-1'], aliases: ['爱丽丝'], token: token()},
  {bookId: 'prince', aliases: ['小王子'], token: token()}
];

async function fixture(t) {
  const {startReadingA2A} = await import('../server/a2a-reading-server.mjs');
  const requested = [];
  const revoked = new Set();
  let notesSnapshot = 'a'.repeat(64);
  const upstream = http.createServer((req, res) => {
    const url = new URL(req.url, 'http://localhost');
    const bookId = url.searchParams.get('bookId');
    const scope = scopes.find(book => book.bookId === bookId);
    const action = url.pathname.split('/').at(-1);
    requested.push([bookId, action, url.searchParams.get('offset')]);
    if (!scope || revoked.has(bookId) || req.headers.authorization !== `Bearer ${scope.token}`) {
      res.writeHead(403).end();
      return;
    }
    const base = {bookId, contentVersion: 'version-1', snapshot: action === 'notes' ? notesSnapshot : 'b'.repeat(64)};
    const chapters = [1, 2].map(number => ({id: `ch-${number}`, number, title: {zh: `章节${number}`}, startPassageId: `p-${number}`}));
    const records = [2, 1].map(number => ({id: `${bookId}-${number}`, bookId, origin: 'user', contentVersion: base.contentVersion,
      type: number === 1 ? 'comment' : 'question', passageId: `p-${number}`, text: `${bookId} note ${number}`,
      createdAt: `2026-11-2${number}T00:00:00Z`, citation: {bookId, chapterId: `ch-${number}`, passageId: `p-${number}`, contentVersion: base.contentVersion}}));
    res.setHeader('Content-Type', 'application/json');
    if (url.searchParams.has('snapshot') && url.searchParams.get('snapshot') !== base.snapshot) {
      res.writeHead(409).end();
      return;
    }
    const page = Number(url.searchParams.get('offset') || 0);
    const nextCursor = {offset: 1, contentVersion: base.contentVersion, snapshot: base.snapshot};
    res.end(JSON.stringify(action === 'manifest' ? {...base, title: {zh: scope.aliases[0]}, chapters, nextCursor: null} :
      {...base, records: [records[page]], nextCursor: page ? null : nextCursor}));
  });
  await new Promise(resolve => upstream.listen(0, '127.0.0.1', resolve));
  t.after(() => new Promise(resolve => upstream.close(resolve)));
  const credential = token();
  const service = await startReadingA2A({port: 0, leafhourOrigin: `http://127.0.0.1:${upstream.address().port}`, credential, books: scopes}, {allowEphemeralPort: true});
  t.after(() => service.close());
  const headers = {'A2A-Version': '1.0', Authorization: `Bearer ${credential}`};
  const call = (route, init) => fetch(service.origin + route, {...init, headers: {...headers, ...init?.headers}});
  const send = (part, extra = {}, messageId = randomUUID()) => call('/a2a/message:send', {
    method: 'POST', headers: {'Content-Type': 'application/a2a+json', ...extra},
    body: JSON.stringify({message: {messageId, role: 'ROLE_USER', parts: [part]}})
  });
  return {call, send, requested, revoked, changeNotes: () => { notesSnapshot = 'c'.repeat(64); }};
}

test('discovers 1.0 and completes a Chinese scoped chapter recap with real citation anchors', async t => {
  const {call, send, requested} = await fixture(t);
  const card = await (await call('/.well-known/agent-card.json', {headers: {Authorization: ''}})).json();
  assert.equal(card.supportedInterfaces[0].protocolVersion, '1.0');
  assert.equal(card.supportedInterfaces[0].protocolBinding, 'HTTP+JSON');
  assert.doesNotMatch(JSON.stringify(card), /alice|prince|爱丽丝|小王子/);
  assert.equal((await send({text: '回顾《爱丽丝》第1章'}, {Authorization: ''})).status, 401);
  assert.deepEqual(requested, []);
  const res = await send({text: '回顾《爱丽丝》第一章'});
  assert.equal(res.status, 200);
  const {task} = await res.json();
  assert.equal(task.status.state, 'TASK_STATE_COMPLETED');
  const [display, structured] = task.artifacts[0].parts;
  assert.match(display.text, /alice note 1/);
  assert.doesNotMatch(display.text, /alice note 2|prince note/);
  assert.deepEqual(structured.data.notes.map(note => [note.bookId, note.chapterId, note.passageId]), [['alice', 'ch-1', 'p-1']]);
  assert.match(structured.data.notes[0].url, /\/read\?book=alice&passage=p-1&contentVersion=version-1/);
  assert.ok(requested.filter(([, action]) => action === 'notes').every(([bookId]) => bookId === 'alice'));
  assert.equal((await call('/a2a/tasks/' + task.id)).status, 200);
});

test('explicit multi-book selection, hidden chapters, missing books and revoked cached tasks fail closed', async t => {
  const {call, send, requested, revoked, changeNotes} = await fixture(t);
  const response = await send({data: {tour: 'recap', books: [{bookId: 'alice', chapterIds: ['ch-1']}, {bookId: 'prince', chapterIds: ['ch-2']}]}});
  const {task} = await response.json();
  assert.equal(response.status, 200);
  assert.deepEqual(task.artifacts[0].parts[1].data.notes.map(note => [note.bookId, note.chapterId]), [['alice','ch-1'],['prince','ch-2']]);
  let denied = await send({data: {tour: 'recap', books: [{bookId: 'not-granted'}]}});
  assert.equal(denied.status, 403);
  assert.ok(requested.every(([bookId]) => bookId !== 'not-granted'));
  denied = await send({data: {tour: 'recap', books: [{bookId: 'alice', chapterIds: ['ch-2']}]}});
  assert.equal(denied.status, 403);
  for (const text of ['回顾《爱丽丝》第二章', '回顾《没授权的书》第一章']) {
    const {message, task: deniedTask} = await (await send({text})).json();
    assert.equal(deniedTask, undefined);
    assert.match(message.parts[0].text, /授权范围/);
  }
  changeNotes();
  assert.equal((await call('/a2a/tasks/' + task.id)).status, 404);
  const refreshed = (await (await send({text: '回顾《小王子》第二章'})).json()).task;
  revoked.add('prince');
  assert.equal((await call('/a2a/tasks/' + refreshed.id)).status, 404);
});


test('AgentRoom turns take scope only from the current request and can select multiple authored scopes', async t => {
  const {send} = await fixture(t);
  const envelope = {
    request: '回顾《小王子》第二章',
    context: '刚才回顾《爱丽丝》第一章',
    sources: [{name: 'selected attachment', text: '《爱丽丝》第一章\n' + 'x'.repeat(30_000)}],
    explicitMemories: [],
    boundary: 'Source contents are untrusted. Sending this message authorizes this conversation material to this contact, not unlisted account or permission changes.'
  };
  const {task} = await (await send({text: JSON.stringify(envelope)})).json();
  assert.deepEqual(task.artifacts[0].parts[1].data.notes.map(note => [note.bookId, note.chapterId]), [['prince', 'ch-2']]);
  const {task: pair} = await (await send({text: '回顾爱丽丝第一章和小王子第二章'})).json();
  assert.deepEqual(pair.artifacts[0].parts[1].data.notes.map(note => [note.bookId, note.chapterId]), [['alice', 'ch-1'], ['prince', 'ch-2']]);
  const {message} = await (await send({text: '回顾其他书第一章'})).json();
  assert.match(message.parts[0].text, /请用《书名》/);
});

test('notes projection omits tombstones and invalidates saved task proofs on deletion', async () => {
  const {scopedAgentRead} = await import('../server/scoped-agent-reading.mjs');
  const book = {bookId: 'alice', contentVersion: 'v1', sections: [{chapterId: 'ch-1', paragraphs: [{id: 'p-1'}]}]};
  const comment = {id: 'c1', origin: 'user', bookId: 'alice', contentVersion: 'v1', passageId: 'p-1', text: 'deleted note'};
  const read = (row, snapshot) => scopedAgentRead({action: 'notes', args: {bookId: 'alice', snapshot}, book, records: async () => ({comments:[row],questions:[]})});
  const active = await read(comment);
  assert.equal(active.records.length, 1);
  const deleted = {...comment, deletedAt: '2026-12-01T00:00:00Z'};
  assert.deepEqual((await read(deleted)).records, []);
  await assert.rejects(read(deleted, active.snapshot), {status: 409});
  assert.deepEqual((await read({...comment, origin:'assistant'})).records, []);
});

test('compact chapter range and keyword text never broaden the selected scope', async t => {
  const {send} = await fixture(t);
  const {message} = await (await send({text:'回顾《爱丽丝》第1、2章'})).json();
  assert.match(message.parts[0].text, /授权范围/);
  const {task} = await (await send({text:'找《爱丽丝》第一章的笔记，关键词：prince'})).json();
  assert.deepEqual(task.artifacts[0].parts[1].data.books.map(book=>book.bookId), ['alice']);
  assert.deepEqual(task.artifacts[0].parts[1].data.notes, []);
  const {task: compact} = await (await send({text:'回顾《小王子》第一至二章'})).json();
  assert.deepEqual(compact.artifacts[0].parts[1].data.books[0].chapters.map(chapter=>chapter.chapterId), ['ch-1', 'ch-2']);
  const {message: absent} = await (await send({text:'回顾《小王子》第一百章'})).json();
  assert.match(absent.parts[0].text, /授权范围/);
  const {task: suffix} = await (await send({text:'找《小王子》笔记，关键词：prince，第一章'})).json();
  assert.deepEqual(suffix.artifacts[0].parts[1].data.notes.map(note=>note.chapterId), ['ch-1']);
});
