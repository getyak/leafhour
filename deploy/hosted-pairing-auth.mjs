import {createHmac, randomBytes, randomInt, timingSafeEqual} from 'node:crypto';
import {digest} from '../server/document-import.mjs';
import {authFailure} from '../server/auth-policy.mjs';

const lifetime = 180000;
const maxRequestsPerBucket = 32;
const nonce = () => randomBytes(32).toString('base64url');
const isNonce = value => typeof value === 'string' && /^[\w-]{43}$/.test(value) &&
  Buffer.from(value,'base64url').toString('base64url') === value;
const invalid = () => authFailure('auth.error.generic','这个扫码请求已失效，请在电脑上重新生成。',410);
const changed = () => authFailure('auth.error.generic','登录账号已切换，请重新打开登录窗口。',409);
const denied = () => authFailure('auth.error.generic','请核对电脑上的确认码。',403);

export function createHostedPairingAuth({store,clock,userFor,sourceFor,createPairedSession}) {
  const keyFor = hash => 'auth/pairing/v1/'+hash.slice(0,2);
  const active = row => !!row && row.expiresAt > clock();
  const codeMatches = (a,b) => typeof b === 'string' && b.length === 6 && /^[0-9]{6}$/.test(b) &&
    timingSafeEqual(Buffer.from(a),Buffer.from(b));

  function index(input) {
    if (!isNonce(input?.id)) throw invalid();
    const hash = digest(input.id);
    return {key:keyFor(hash),hash};
  }

  function checked(data,hash,verifier,target) {
    const row = data?.[hash];
    if (!active(row)) throw invalid();
    if (target && (row.target !== target || !isNonce(verifier) ||
      !timingSafeEqual(Buffer.from(row.verifierHash,'hex'),Buffer.from(digest(verifier),'hex')))) throw invalid();
    return row;
  }

  async function start(input,{token,target}) {
    if (!['web','macos'].includes(target) || input?.target !== target) throw authFailure('auth.error.generic','此设备无法请求扫码登录。',403);
    if (await userFor(token)) throw changed();
    const id = nonce(), verifier = nonce(), hash = digest(id);
    const confirmationCode = String(randomInt(1000000)).padStart(6,'0');
    const row = {target,confirmationCode,verifierHash:digest(verifier),expiresAt:clock()+lifetime};
    await store.mutate(keyFor(hash),{},data=>{
      for (const [id,entry] of Object.entries(data)) if (!active(entry)) delete data[id];
      if (Object.keys(data).length >= maxRequestsPerBucket) {
        throw authFailure('auth.error.rateLimited','扫码请求较多，请稍后重试。',429);
      }
      data[hash] = row;
    });
    return {id,verifier,confirmationCode,expiresIn:lifetime/1000,pollInterval:2};
  }

  async function authorizeSource(token,owner) {
    const source = await sourceFor(token);
    if (!source) throw authFailure('auth.error.generic','请先在 iPhone 上登录 Leafhour。',401);
    if (owner !== source.ownerID) throw changed();
    return source;
  }

  async function inspect(input,{token,owner}) {
    await authorizeSource(token,owner);
    const {key,hash} = index(input);
    const row = checked(await store.read(key,null),hash);
    if (row.approval) throw invalid();
    return {target:row.target,confirmationCode:row.confirmationCode,expiresIn:Math.ceil((row.expiresAt-clock())/1000)};
  }

  async function approve(input,{token,owner}) {
    const source = await authorizeSource(token,owner);
    const {key,hash} = index(input);
    const salt = nonce();
    await store.mutate(key,{},data=>{
      const row = checked(data,hash);
      if (!codeMatches(row.confirmationCode,input.confirmationCode)) throw denied();
      if (row.approval) {
        if (row.approval.sourceKey !== source.sourceKey) throw invalid();
        return;
      }
      row.approval = {...source,salt};
    });
    return {status:'approved'};
  }

  async function poll(input,{token,target}) {
    const {key,hash} = index(input);
    const row = checked(await store.read(key,null),hash,input.verifier,target);
    const sessionToken = row.approval && createHmac('sha256',row.approval.salt).update(input.verifier).digest('base64url');
    if (token !== sessionToken && await userFor(token)) throw changed();
    if (!row.approval) return {status:'pending'};
    // Commit the grant before creating its session. A lost response can recover
    // the same credential, while a cancellation that wins this race burns it.
    if (!row.redeemed) {
      await store.mutate(key,{},data=>{
        const current = checked(data,hash,input.verifier,target);
        if (current.approval?.salt !== row.approval.salt) throw invalid();
        current.redeemed = true;
      });
    }
    const {sourceKey,ownerID} = row.approval;
    const user = await createPairedSession(sessionToken,{sourceKey,ownerID,target,expiresAt:row.expiresAt});
    return {status:'complete',token:sessionToken,user};
  }

  async function cancel(input,{target}) {
    const {key,hash} = index(input);
    return store.mutate(key,{},data=>{
      const row = checked(data,hash,input.verifier,target);
      if (row.redeemed) return {cancelled:false};
      delete data[hash];
      return {cancelled:true};
    });
  }

  return {start,inspect,approve,poll,cancel};
}
