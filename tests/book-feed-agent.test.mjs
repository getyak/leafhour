import assert from 'node:assert/strict';
import test from 'node:test';
import {createServer} from 'node:http';
import {mkdtemp, readFile, rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createBookFeedAgent} from '../server/book-feed-agent.mjs';
import {BOOK_FEED_GAME_PROMPT, createBookFeedGenerator} from '../harness/book-feed-agent.mjs';
import {executionAuthority} from '../packages/domain/execution-authority.mjs';
import {createChatBridge, createChatBudget} from '../harness/chat-generator.mjs';
import {withProviderMeter} from '../server/provider-metering.mjs';
import {AI_PRIVACY_REVISION, privacyErrorDetails} from '../server/account-privacy.mjs';
import {createPortal} from '../server/portal.mjs';

const user = {id: 'feed-reader'};
const input = {packID: 'carse-opening', cardID: 'rules', language: 'en', move: 1};
const scene = {
  title: 'Only ten minutes left', scene: 'The visitors agree to try five-a-side. Your goalkeeper asks who is allowed to keep score.',
  cue: 'tension', choices: ['Start without a scoreboard', 'Ask both captains to agree']
};
const finale = {
  title: 'Another date', scene: 'The captains ask you to keep score. Before you go, someone books the field for Sunday.',
  cue: 'ending', choices: [], lens: 'What did the group agree to keep going?'
};
const status = expected => error => error.status === expected;

async function fixture(t, options = {}) {
  const dataDir = await mkdtemp(path.join(tmpdir(), 'leafhour-book-feed-'));
  t.after(() => rm(dataDir, {recursive: true, force: true}));
  return createBookFeedAgent({dataDir, generator: async () => scene, ...options});
}

test('every tap runs the shared harness with the chosen move and a bounded scene history', async t => {
  const contexts = [];
  const generator = createBookFeedGenerator({makeGenerator: options => {
    assert.equal(options.systemPrompt, BOOK_FEED_GAME_PROMPT);
    assert.equal(options.maxRequests, 1);
    assert.equal(options.maxToolCalls, 0);
    return async job => {
      assert.equal(executionAuthority().ownerId, user.id);
      assert.deepEqual(job.tools.definitions, []);
      assert.deepEqual(job.history, []);
      contexts.push(JSON.parse(options.inputEncoder(job)));
      return {summary: JSON.stringify(job.context.mustEnd ? finale : scene)};
    };
  }});
  const run = await fixture(t, {generator});
  const first = await run(user, input);
  const second = await run(user, {...input, state: first.state});
  const third = await run(user, {...input, move: 0, state: second.state});
  assert.equal(contexts[0].move, 'Agree on five-a-side');
  assert.deepEqual(contexts[0].history, []);
  assert.equal(contexts[1].move, scene.choices[1]);
  assert.deepEqual(contexts[1].history, [{move: 'Agree on five-a-side', scene: scene.scene}]);
  assert.equal(contexts[2].history.length, 2);
  assert.equal(contexts[2].move, scene.choices[0]);
  assert.equal(contexts[2].mustEnd, true);
  assert.equal(third.state, null);
  assert.equal(third.step, 3);
  assert.equal(third.lens, finale.lens);
});

test('all six editorial cards expose each initial move to the prompt', async t => {
  const moves = [];
  const run = await fixture(t, {generator: async ({context}) => { moves.push(context.move); return finale; }});
  for (const cardID of ['purpose', 'levels', 'rules', 'limits', 'conditions', 'transfer']) {
    for (let move = 0; move < (cardID === 'transfer' ? 3 : 2); move++) {
      const beat = await run(user, {...input, cardID, move, language: 'zh'});
      assert.equal(beat.step, 1);
    }
  }
  assert.deepEqual(moves, [
    '终场', '下周', '赢下今天', '还有下次', '等齐再踢', '商量改成五人制', '赛场上', '赛场外',
    '只约老队员', '给新人留位置', '学语言', '做项目', '一起运动'
  ]);
});

test('continuation is private, tamper-evident, scoped to one card and expires', async t => {
  let now = 0, calls = 0;
  const run = await fixture(t, {clock: () => now, generator: async () => { calls++; return scene; }});
  const first = await run(user, input);
  const next = {...input, state: first.state};
  await assert.rejects(run({id: 'another-reader'}, next), status(410));
  await assert.rejects(run(user, {...next, state: (first.state[0] === 'e' ? 'f' : 'e') + first.state.slice(1)}), status(410));
  await assert.rejects(run(user, {...next, cardID: 'conditions'}), status(410));
  await assert.rejects(run(user, {...next, language: 'zh'}), status(410));
  await assert.rejects(run(user, {...next, move: 2}), status(400));
  await assert.rejects(run(user, {...next, scene: 'injected text'}), status(400));
  now += 30 * 60 * 1000;
  await assert.rejects(run(user, next), status(410));
  assert.equal(calls, 1);
});

test('consent denial and session loss stop delivery, and malformed outcomes stay out of the card', async t => {
  let allowed = false, calls = 0;
  const run = await fixture(t, {
    permit: async () => {
      if (!allowed) throw Object.assign(Error('consent'), {status: 428});
    },
    generator: async () => { calls++; return {...scene, choices: ['Same', 'same']}; }
  });
  await assert.rejects(run(user, input), status(428));
  allowed = true;
  await assert.rejects(run(user, input, {authorize: async () => false}), status(401));
  assert.equal(calls, 0);
  await assert.rejects(run(user, input), status(502));
  const revoke = await fixture(t, {
    permit: async () => { if (!allowed) throw Object.assign(Error('consent'), {status: 428}); },
    generator: async () => { allowed = false; return scene; }
  });
  await assert.rejects(revoke(user, input), status(428));
});

test('a disconnect reaches generation and releases capacity without publishing a result', async t => {
  let started;
  const ready = new Promise(resolve => { started = resolve; });
  const run = await fixture(t, {generator: async ({signal}) => {
    started(signal);
    return scene;
  }});
  const controller = new AbortController();
  const request = run(user, input, {signal: controller.signal});
  const rejected = assert.rejects(request, {name: 'AbortError'});
  const signal = await ready;
  controller.abort();
  await rejected;
  assert.equal(signal.aborted, true);
  assert.equal((await run(user, input)).step, 1);
});

test('consent is rechecked by the DSH bridge before it admits a provider request', async t => {
  let allowed = true, dispatched = 0;
  const run = await fixture(t, {
    permit: async () => { if (!allowed) throw Object.assign(Error('consent'), {status: 428}); },
    generator: async ({authorizeDispatch, signal}) => {
      const bridge = await createChatBridge({
        signal, authorizeDispatch,
        budget: {dispatchRequest: () => { dispatched++; return {maxTokens: 600}; }}
      });
      try {
        allowed = false;
        const response = await fetch(bridge.url + '/reserve', {
          method: 'POST', headers: {Authorization: 'Bearer ' + bridge.token}, body: '{}'
        });
        assert.equal(response.status, 500);
        return scene;
      } finally { await bridge.close(); }
    }
  });
  await assert.rejects(run(user, input), status(428));
  assert.equal(dispatched, 0);
});

test('Book Feed keeps a single metered provider request under beta accounting', async () => {
  const pricing = JSON.parse(await readFile(new URL('../harness/pricing.json', import.meta.url)));
  const rows = [];
  await withProviderMeter({ownerId: user.id, feature: 'book-feed', funding: 'beta', record: row => rows.push(row)}, async () => {
    const budget = createChatBudget({pricing, maxRequests: 1, maxToolCalls: 0, enforceBudgetInBeta: true,
      clock: () => Date.parse(pricing.checkedAt)});
    const request = {inputBytes: 1024, maxTokens: 600, kind: 'main'};
    assert.deepEqual(await budget.dispatchRequest(request), {maxTokens: 600});
    await assert.rejects(budget.dispatchRequest(request), /budget/i);
    assert.throws(() => budget.tool(), /budget/i);
  });
  assert.equal(rows.length, 1);
  assert.equal(rows[0].feature, 'book-feed');
});

test('the hosted route checks owner and consent and delivers signed continuations', async t => {
  const dataDir = await mkdtemp(path.join(tmpdir(), 'leafhour-book-feed-route-'));
  t.after(() => rm(dataDir, {recursive: true, force: true}));
  const publicOrigin = 'https://fixture.invalid';
  let calls = 0;
  const portal = await createPortal({
    dataDir, publicOrigin, catalogDir: null, disableBackground: true, sendCode: null,
    env: {}, authService: {userFor: async token => token === 'synthetic-session' ? user : null},
    bookFeedGenerator: async ({context}) => (++calls, context.history.length ? finale : scene)
  });
  const http = createServer(async (req, res) => {
    const send = (status, body) => {
      res.writeHead(status, {'Content-Type': 'application/json'});
      res.end(JSON.stringify(body));
    };
    try {
      if (!await portal.handle({req, res, url: new URL(req.url, publicOrigin), send})) send(404, {});
    } catch (error) {
      send(error.status || 500, {error: error.message, ...privacyErrorDetails(error)});
    }
  });
  await new Promise(resolve => http.listen(0, '127.0.0.1', resolve));
  t.after(() => new Promise(resolve => http.close(resolve)));
  const url = 'http://127.0.0.1:' + http.address().port + '/api/library/book-feed/turn';
  const send = (body, owner = user.id, session = 'synthetic-session') => fetch(url, {
    method: 'POST', body: JSON.stringify(body),
    headers: {origin: publicOrigin, cookie: 'marginalia_session=' + session,
      'x-reader-owner': owner, 'content-type': 'application/json'}
  });
  assert.equal((await send(input, 'another-reader')).status, 409);
  assert.equal((await send(input, '', 'invalid')).status, 401);
  const denied = await send(input);
  assert.equal(denied.status, 428);
  assert.equal((await denied.json()).code, 'ai_consent_required');
  assert.equal(calls, 0);
  await portal.privacy.save(user, {revision: AI_PRIVACY_REVISION, stateVersion: 0,
    grants: {readingAI: true, speech: false, transcription: false}});
  const first = await send(input);
  assert.equal(first.status, 200);
  assert.equal(first.headers.get('cache-control'), 'private, no-store');
  const beat = await first.json();
  assert.equal(beat.scene, scene.scene);
  const result = await send({...input, state: beat.state});
  assert.equal(result.status, 200);
  assert.equal((await result.json()).cue, 'ending');
  assert.equal(calls, 2);
});
