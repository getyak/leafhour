import {createHmac, randomBytes, randomUUID, timingSafeEqual} from 'node:crypto';
import path from 'node:path';
import {withBackendExecutionAuthority} from '../packages/domain/execution-authority.mjs';
import {digest, fail} from './document-import.mjs';
import {createLockedJsonStore} from './locked-json-store.mjs';

const packID = 'carse-opening';
const cards = {
  purpose: {
    premise: 'Your team has just won a weekly match 2–1. The score is final.',
    lens: 'A single game can settle a result. Preserving the chance to play again is another aim.',
    moves: [['终场', 'Final whistle'], ['下周', 'Next week']]
  },
  levels: {
    premise: 'Two sides evaluate the same football afternoon, one by the score and one by whether people will come back.',
    lens: 'A single activity can serve both purposes. Sometimes the two pull apart.',
    moves: [['赢下今天', 'Win today'], ['还有下次', 'Play again']]
  },
  rules: {
    premise: 'Two players are missing from the weekly match. You help decide whether to wait or propose five-a-side.',
    lens: 'Agreed rules protect a fair result. Changing a rule together can keep play possible.',
    moves: [['等齐再踢', 'Wait for everyone'], ['商量改成五人制', 'Agree on five-a-side']]
  },
  limits: {
    premise: 'Two choirs are competing for first place. They will meet again after the awards.',
    lens: 'Trying to win a real contest can coexist with keeping a shared practice alive.',
    moves: [['赛场上', 'On stage'], ['赛场外', 'Afterwards']]
  },
  conditions: {
    premise: 'You invite players to the next weekly match. Regulars know the game, while bringing in newcomers takes time.',
    lens: 'Continuing a practice depends on who has a way in and how the group responds when people leave.',
    moves: [['只约老队员', 'Invite the regulars'], ['给新人留位置', 'Make room for newcomers']]
  },
  transfer: {
    premise: 'The reader picks the setting for a fictional scene: a language exam, a project launch, or a sport milestone.',
    lens: 'A goal settles something. Ask what the people in the situation might want to keep doing afterwards.',
    moves: [['学语言', 'Learning a language'], ['做项目', 'Working on a project'], ['一起运动', 'Exercising together']]
  }
};

const maxTurns = 3;
const stateLifetime = 30 * 60 * 1000;
const defaultTimeout = 35000;
const isText = (text, limit) => typeof text === 'string' && text.isWellFormed()
  && text.trim() === text && !!text && text.length <= limit
  && !/[<>\p{Cc}\p{Cf}]|https?:|www\./iu.test(text);

function validateBeat(value, mustEnd) {
  if (!value || !isText(value.title, 58) || !isText(value.scene, 280)
      || !['turn', 'tension', 'opening', 'ending'].includes(value.cue)
      || !Array.isArray(value.choices)) throw fail('这一步暂时无法呈现', 502);
  const ending = value.cue === 'ending';
  if ((mustEnd && !ending) || value.choices.length !== (ending ? 0 : 2)
      || value.choices.some(choice => !isText(choice, 48))
      || new Set(value.choices.map(choice => choice.toLowerCase())).size !== value.choices.length
      || (value.lens != null && (!ending || !isText(value.lens, 150)))) {
    throw fail('这一步暂时无法呈现', 502);
  }
  return {title: value.title, scene: value.scene, cue: value.cue, choices: value.choices, lens: value.lens ?? null};
}

export function createBookFeedAgent({
  dataDir, dataStore = null, signingKey = randomBytes(32), generator,
  clock = Date.now, timeoutMs = defaultTimeout, permit = async () => {}
}) {
  const store = dataStore || createLockedJsonStore({dataDir});
  const limitKey = path.join(dataDir, 'limits', 'book-feed-agent-v1');
  const emptyLimits = {requests: [], active: {}};
  const sign = (owner, payload) => createHmac('sha256', signingKey)
    .update('leafhour-book-feed-v1\0').update(owner).update('\0').update(payload).digest();
  function readState(owner, token, input) {
    const [payload, signature] = token.split('.');
    const received = Buffer.from(signature, 'base64url');
    const expected = sign(owner, payload);
    if (received.length === expected.length && timingSafeEqual(received, expected)) {
      const value = JSON.parse(Buffer.from(payload, 'base64url').toString());
      if (value.cardID === input.cardID && value.language === input.language && value.expires > clock()) return value;
    }
    throw fail('这一局已经过期，请重新开始', 410);
  }
  async function reserve(owner, nonce) {
    const now = clock();
    return store.mutate(limitKey, emptyLimits, row => {
      row.requests = row.requests.filter(request => request.at > now - 86400000);
      for (const [id, lease] of Object.entries(row.active)) if (lease.expires <= now) delete row.active[id];
      const leases = Object.values(row.active);
      if (leases.filter(lease => lease.owner === owner).length >= 2 || leases.length >= 4 || row.requests.length >= 500
          || row.requests.filter(request => request.owner === owner && request.at > now - 3600000).length >= 30) {
        throw fail('现在有点忙，请稍后接着玩', 429);
      }
      row.requests.push({owner, at: now});
      row.active[nonce] = {owner, expires: now + timeoutMs + 10000};
      return null;
    });
  }

  return async function turn(user, input, {signal, authorize} = {}) {
    if (!user?.id || user.is_anonymous) throw fail('请先登录以继续这一步', 401);
    if (!input || typeof input !== 'object' || Array.isArray(input) || input.packID !== packID
        || typeof input.cardID !== 'string' || !Object.hasOwn(cards, input.cardID)
        || !['zh', 'en'].includes(input.language) || !Number.isInteger(input.move)
        || input.move < 0 || Object.keys(input).some(key => !['packID', 'cardID', 'language', 'move', 'state'].includes(key))
        || (input.state !== undefined && (typeof input.state !== 'string' || input.state.length > 3800
          || !/^[\w-]+\.[\w-]{43}$/.test(input.state)))) throw fail('无法识别这一步', 400);
    if (!generator) throw fail('这张卡暂时无法连到 Agent', 503);
    const isAuthorized = async () => {
      signal?.throwIfAborted();
      if (authorize && !(await authorize())) throw fail('登录已失效，请重新进入书房', 401);
      await permit(user);
      signal?.throwIfAborted();
      return true;
    };
    await isAuthorized();
    const card = cards[input.cardID];
    const previous = input.state ? readState(user.id, input.state, input) : null;
    const history = previous?.history || [];
    const step = history.length + 1;
    const candidates = previous?.choices ?? card.moves.map(move => move[input.language === 'zh' ? 0 : 1]);
    const move = candidates[input.move];
    if (!move || step > maxTurns) throw fail('这一步不在当前选择里', 400);
    const nonce = randomUUID(), owner = digest(user.id);
    const timeout = AbortSignal.timeout(timeoutMs);
    const runSignal = signal ? AbortSignal.any([signal, timeout]) : timeout;
    await reserve(owner, nonce);
    try {
      await isAuthorized();
      runSignal.throwIfAborted();
      const mustEnd = step === maxTurns;
      const context = {language: input.language, premise: card.premise, readingLens: card.lens, history, move, mustEnd};
      const authorizeDispatch = async () => {
        runSignal.throwIfAborted();
        await isAuthorized();
      };
      const value = await withBackendExecutionAuthority(user, isAuthorized, () =>
        generator({context, signal: runSignal, authorizeDispatch}));
      runSignal.throwIfAborted();
      const beat = validateBeat(value, mustEnd);
      await isAuthorized();
      runSignal.throwIfAborted();
      if (!beat.choices.length) return {...beat, step, state: null};
      const payload = Buffer.from(JSON.stringify({
        cardID: input.cardID, language: input.language, expires: clock() + stateLifetime,
        history: [...history, {move, scene: beat.scene}], choices: beat.choices
      })).toString('base64url');
      return {...beat, step, state: payload + '.' + sign(user.id, payload).toString('base64url')};
    } catch (error) {
      if (timeout.aborted) throw fail('这一步超时了，可以重试', 504);
      if (runSignal.aborted || [401, 403, 428].includes(error?.status)) throw error;
      await isAuthorized();
      throw fail('这一步暂时无法呈现，可以重试', 502);
    } finally {
      // Expiry still frees capacity when durable storage is briefly unavailable.
      await store.mutate(limitKey, emptyLimits, row => { delete row.active[nonce]; return null; }).catch(() => {});
    }
  };
}
