import path from 'node:path';

export const AUTH_ACCEPTANCE_ORIGIN = 'https://acceptance.leafhour.com';
const READS = new Set(['/api/auth/session', '/api/auth/identities', '/api/auth/native/authorize', '/api/auth/callback',
 '/api/account/profile', '/api/account/privacy', '/api/account/ui-preferences', '/api/account/reading-preferences', '/api/account/preference-memory']);
const POSTS = new Set(['/api/auth/password', '/api/auth/code', '/api/auth/verify', '/api/auth/logout',
 '/api/auth/session/activity', '/api/auth/oauth', '/api/auth/native/start', '/api/auth/native/exchange', '/api/auth/native/cancel',
 '/api/auth/pairing/start', '/api/auth/pairing/inspect', '/api/auth/pairing/approve', '/api/auth/pairing/poll', '/api/auth/pairing/cancel']);

export function acceptanceEnvironment(env, {publicOrigin, candidateReadOnly, port}) {
 if(env.LEAFHOUR_AUTH_ACCEPTANCE !== undefined && !['0','1'].includes(env.LEAFHOUR_AUTH_ACCEPTANCE))throw Error('Invalid authentication acceptance mode');
 if(env.LEAFHOUR_AUTH_ACCEPTANCE !== '1')return null;
 if(candidateReadOnly || publicOrigin !== AUTH_ACCEPTANCE_ORIGIN || env.READER_ADDITIONAL_WEB_ORIGINS ||
    env.SUPABASE_URL!=='https://data.leafhour.com'||env.SUPABASE_INTERNAL_URL!=='http://127.0.0.1:18430'||
    ![0,18341].includes(port) || path.basename(env.LEAFHOUR_DATA_DIR) !== 'leafhour-auth-acceptance')throw Error('Authentication acceptance requires isolated application and data origins, port and data directory');
 const allowed = new Set(['SUPABASE_URL','SUPABASE_INTERNAL_URL','SUPABASE_SECRET_KEY','SUPABASE_PUBLISHABLE_KEY','SUPABASE_MIGRATED_AUTH_ISSUER',
  'READER_PUBLIC_ORIGIN','READER_EMAIL_ENABLED','LEAFHOUR_SOURCE_COMMIT','LEAFHOUR_DATA_DIR','LEAFHOUR_API_PORT',
  'LEAFHOUR_WEB_ROOT','LEAFHOUR_TEMPLATE_ROOT','LEAFHOUR_AUTH_ACCEPTANCE','NODE_ENV','PATH','HOME','TMPDIR']);
 return {...Object.fromEntries(Object.entries(env).filter(([key])=>allowed.has(key))),
  READER_BILLING_ENABLED:'false', LEAFHOUR_OBSERVABILITY_ENABLED:'false'};
}

export function acceptanceRequestAllowed(method, pathname) {
 if(pathname.startsWith('/api/') || pathname === '/api')return method==='GET'&&READS.has(pathname)||method==='POST'&&POSTS.has(pathname);
 if(!['GET','HEAD'].includes(method) || /^(?:\/mcp(?:\/|$)|\/oauth(?:\/|$)|\/\.well-known(?:\/|$)|\/read(?:\/|$))/.test(pathname))return false;
 return true; // Existing SSR/static routing still determines whether the asset exists.
}
