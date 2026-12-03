import path from 'node:path';
import {pathToFileURL} from 'node:url';
import {loadLocalEnvironment} from '../server/local-env.mjs';
import {BILLING_PLANS,DEFAULT_TRIAL_POINTS_PER_ACCOUNT,parseBillingPoints} from '../server/billing-plans.mjs';
import {validateBillingProduct} from '../server/billing-product.mjs';

const products=BILLING_PLANS.map(plan=>({...plan,name:plan.key==='reading_monthly_100'?'Leafhour · 100 reading points monthly':'Leafhour · 1200 reading points yearly',billing_type:plan.billingType,billing_period:plan.billingPeriod}));
const required=['CREEM_API_KEY','CREEM_WEBHOOK_SECRET','SUPABASE_URL','SUPABASE_SECRET_KEY','READER_PUBLIC_ORIGIN'];
const fail=code=>{throw Object.assign(new Error(code),{code});};

// An inventory is not an attestation: readiness still needs authoritative
// product/schema checks and executed checkout/webhook acceptance.
export function billingConfiguration(env={}){
 const missing=required.filter(key=>typeof env[key]!=='string'||!env[key].trim());
 if(!products.some(p=>typeof env[p.variable]==='string'&&env[p.variable].trim()))missing.push(...products.map(p=>p.variable));
 if(!['test','live'].includes(env.CREEM_MODE))missing.push('CREEM_MODE');
 if(env.READER_BILLING_ENABLED!=='true')missing.push('READER_BILLING_ENABLED');
 if(env.CREEM_MODE==='live'&&env.READER_BILLING_SCHEMA_VERIFIED!=='true')missing.push('READER_BILLING_SCHEMA_VERIFIED');
 const grant=parseBillingPoints(env.READER_BILLING_TRIAL_POINTS_PER_ACCOUNT??String(DEFAULT_TRIAL_POINTS_PER_ACCOUNT));
 const budget=parseBillingPoints(env.READER_BILLING_TRIAL_BUDGET_POINTS);
 const checkout=env.READER_BILLING_CHECKOUT_ENABLED??'true';
 if(grant===null)missing.push('READER_BILLING_TRIAL_POINTS_PER_ACCOUNT');
 if(budget===null||grant!==null&&budget<grant)missing.push('READER_BILLING_TRIAL_BUDGET_POINTS');
 if(!['true','false'].includes(checkout))missing.push('READER_BILLING_CHECKOUT_ENABLED');
 return {ready:false,configurationComplete:missing.length===0,mode:['test','live'].includes(env.CREEM_MODE)?env.CREEM_MODE:null,missing,webhookPath:'/api/webhooks/creem',requiredSchemaVersion:env.CREEM_PRODUCT_READING_YEARLY_1200?3:2,checkoutEnabled:checkout==='true',trialPointsPerVerifiedAccount:grant,suggestedTrialCampaignPoints:10000};
}

export async function prepareBillingProducts({env={},fetcher=globalThis.fetch,createMissing=false}={}){
 const mode=env.CREEM_MODE;
 if(!['test','live'].includes(mode)||typeof env.CREEM_API_KEY!=='string'||!env.CREEM_API_KEY)fail('billing_setup_configuration_missing');
 let origin;
 try{const url=new URL(env.READER_PUBLIC_ORIGIN);if(url.protocol!=='https:'||url.username||url.password||url.port||url.search||url.hash||url.pathname!=='/')throw Error();origin=url.origin;}catch{fail('billing_setup_origin_invalid');}
 const base=mode==='live'?'https://api.creem.io':'https://test-api.creem.io',environment={},created=[],missingProducts=[];
 async function request(url,{body,idempotencyKey}={}){
  let response,data;
  try{response=await fetcher(url,{method:body?'POST':'GET',headers:{'x-api-key':env.CREEM_API_KEY,...(body?{'Content-Type':'application/json','Idempotency-Key':idempotencyKey}:{})},...(body?{body:JSON.stringify(body)}:{}),signal:AbortSignal.timeout(15000)});if(!response.ok)fail('billing_setup_supplier_unavailable');data=await response.json();}
  catch{fail('billing_setup_supplier_unavailable');}
  return data;
 }
 function remember(p,product,productId){
  if(typeof productId!=='string'||!/^prod_[A-Za-z0-9_-]+$/.test(productId))fail('billing_setup_product_id_invalid');
  validateBillingProduct(product,{productId,mode,productKey:p.key});environment[p.variable]=productId;
 }
 // Validate every configured offer before any supplier mutation.
 // Retired one-time configuration is never a sale or setup dependency.
 for(const p of products){
  const existing=env[p.variable];
  if(existing){if(!/^prod_[A-Za-z0-9_-]+$/.test(existing))fail('billing_setup_product_id_invalid');remember(p,await request(base+'/v1/products/'+encodeURIComponent(existing)),existing);}
 }
 for(const p of products){
  if(environment[p.variable])continue;
  if(createMissing){
   let product;
   product=await request(base+'/v1/products',{idempotencyKey:'leafhour-'+mode+'-'+p.key+'-usd'+p.amount+'-v1',body:{name:p.name,description:p.points+' reading points delivered upfront after each successful '+(p.interval==='year'?'yearly':'monthly')+' payment. Cancel future renewals in the customer portal. Points accumulate without expiry.',price:p.amount,currency:'USD',billing_type:p.billing_type,...(p.billing_period?{billing_period:p.billing_period}:{}),tax_mode:'exclusive',tax_category:'saas',default_success_url:origin+'/pricing'}});
   created.push(p.key);
   remember(p,product,product?.id);
  }else{missingProducts.push(p.key);continue;}
 }
 return {mode,environment,created,missingProducts,webhookUrl:origin+'/api/webhooks/creem',liveBillingEnabled:false};
}

async function main(){
 const args=process.argv.slice(2);
 if(args.includes('--help')){console.log('Usage: node tools/configure-billing.mjs [--check | --create-products]\nReads protected environment variables and the existing local .env. Never prints credentials. Default --check makes no supplier writes. --create-products creates only the missing approved US$5 monthly and US$50 yearly products with stable idempotency; it does not enable billing, configure webhooks, migrate databases or charge a customer.');return;}
 if(args.some(arg=>!['--check','--create-products'].includes(arg))||args.includes('--check')&&args.includes('--create-products'))fail('billing_setup_invalid_arguments');
 const env={...process.env};await loadLocalEnvironment({env});
 const inventory=billingConfiguration(env);
 if(inventory.mode&&env.CREEM_API_KEY&&env.READER_PUBLIC_ORIGIN){
  const prepared=await prepareBillingProducts({env,createMissing:args.includes('--create-products')});console.log(JSON.stringify({...inventory,products:prepared},null,2));
 }else{
  console.log(JSON.stringify(inventory,null,2));
  if(args.includes('--create-products'))fail('billing_setup_configuration_missing');
 }
 if(!inventory.configurationComplete)process.exitCode=1;
}
if(process.argv[1]&&import.meta.url===pathToFileURL(path.resolve(process.argv[1])).href)main().catch(error=>{console.error(['billing_setup_configuration_missing','billing_setup_origin_invalid','billing_setup_product_id_invalid','billing_setup_supplier_unavailable','billing_setup_invalid_arguments','billing_product_unverified'].includes(error.code)?error.code:'billing_setup_failed');process.exitCode=1;});
