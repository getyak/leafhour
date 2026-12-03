import test from 'node:test';
import assert from 'node:assert/strict';
import {createBillingRuntime} from '../server/billing-runtime.mjs';
test('disabled billing leaves self-hosted reading independent of payment credentials',async()=>{
 const b=await createBillingRuntime({env:{}});assert.equal(b.enabled,false);assert.equal((await b.catalog()).available,false);assert.deepEqual((await b.catalog()).products.map(p=>p.key),['reading_monthly_100','reading_yearly_1200']);
});
test('enabled live billing without durable configuration blocks generation without taking down reading',async()=>{
 const b=await createBillingRuntime({env:{READER_BILLING_ENABLED:'true',CREEM_MODE:'live'}});
 assert.equal(b.enabled,true);assert.equal((await b.catalog()).available,false);
 await assert.rejects(b.quote({ownerId:'u',action:'translation',scope:{bookId:'b',contentVersion:'v',requestHash:'h'}}),e=>e.status===503);
});
test('invalid environment or campaign budget never silently enables live billing',async()=>{
 for(const env of [{CREEM_MODE:'typo'},{CREEM_MODE:'live',READER_BILLING_TRIAL_BUDGET_POINTS:'-1'}]){
  const b=await createBillingRuntime({env:{READER_BILLING_ENABLED:'true',...env}});assert.equal((await b.catalog()).available,false);
 }
});

test('configured trial grants are once per verified account and share a finite campaign budget',async()=>{
 const {createBillingMemoryStore}=await import('../server/billing-memory-store.mjs');
 const store=createBillingMemoryStore();
 const env={READER_BILLING_ENABLED:'true',READER_USAGE_POLICY:'metered',CREEM_MODE:'test',
  READER_BILLING_TRIAL_POINTS_PER_ACCOUNT:'2500',READER_BILLING_TRIAL_BUDGET_POINTS:'5000'};
 const runtime=()=>createBillingRuntime({env,store,creem:{mode:'test'}});
 let billing=await runtime();
 assert.equal((await billing.catalog()).trialUnits,2500_000_000);
 await assert.rejects(async()=>billing.trial({ownerId:'unverified'}),{code:'verified_account_required'});
 const results=await Promise.allSettled(['first','second','third'].map(ownerId=>billing.trial({ownerId,verified:true})));
 assert.equal(results.filter(row=>row.status==='fulfilled').length,2);
 assert.equal(results.find(row=>row.status==='rejected').reason.code,'trial_budget_exhausted');
 const firstOwner=['first','second','third'][results.findIndex(row=>row.status==='fulfilled')];
 billing=await runtime();
 assert.equal((await billing.trial({ownerId:firstOwner,verified:true})).availableUnits,2500_000_000);
 assert.equal((await billing.entries({ownerId:firstOwner})).entries.filter(row=>row.type==='grant').length,1);
});

test('pausing trial grants with zero leaves existing balances and new quotes available',async()=>{
 const {createBillingMemoryStore}=await import('../server/billing-memory-store.mjs');
 const store=createBillingMemoryStore();
 await store.command('trial',{mode:'test',ownerId:'existing',grantId:'existing-trial',units:10_000_000});
 const billing=await createBillingRuntime({env:{READER_BILLING_ENABLED:'true',READER_USAGE_POLICY:'metered',CREEM_MODE:'test',
  READER_BILLING_TRIAL_POINTS_PER_ACCOUNT:'0',READER_BILLING_TRIAL_BUDGET_POINTS:'9000'},store,creem:{mode:'test'}});
 assert.equal((await billing.catalog()).trialUnits,0);
 await assert.rejects(async()=>billing.trial({ownerId:'new',verified:true}),{code:'trial_budget_exhausted'});
 assert.equal((await billing.account({ownerId:'existing'})).availableUnits,10_000_000);
 const quote=await billing.quote({ownerId:'existing',action:'translation',scope:{bookId:'b',contentVersion:'v',requestHash:'h'}});
 assert.equal(quote.units,1_000_000);
});
