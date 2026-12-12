import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {parseHTML} from 'linkedom';
import {publicShelfLinks} from '../app/shelf-links.mjs';
import {mountShelfPublish} from '../app/shelf-publish.mjs';

const id='aB_1-r'.repeat(5),origin='https://example.test',endpoint='/api/shelf-projects';
const project={id,revision:3,title:'Reading table',byline:'N',ids:['book-1','book-2']};
const tick=()=>new Promise(resolve=>setImmediate(resolve));
const books=Array.from({length:25},(_,index)=>({
  bookId:'book-'+index,title:'Book '+index,author:'Writer '+index,visibility:'public',resume:{passageId:'secret-place'},journey:'unshared'
})).concat({bookId:'private-1',title:'Secret upload',visibility:'private'});

function setup({projects=[],respond,copy}={}){
  const {document,Event}=parseHTML('<html><body><button id="trigger"></button></body></html>');
  const calls=[],copies=[];
  let owner='account:1',locale='en';
  const api=async(url,data)=>{
    calls.push([url,data]);
    if(respond)return respond(data);
    if(!data)return {projects};
    if(data.revoke)return {revoked:true};
    return {project:{...data,id:data.id||id,revision:(data.revision||0)+1}};
  };
  const trigger=document.querySelector('#trigger');
  const controller=mountShelfPublish({
    trigger,api,origin,getOwner:()=>owner,getLocale:()=>locale,getBooks:()=>books,
    bookCoverLabel:book=>({title:locale+' '+book.title,author:book.author}),bookCoverSearchText:book=>book.title,
    paintBookCover:(art,book)=>{art.dataset.id=book.bookId;},
    writeText:copy||((value)=>copies.push(value))
  });
  const dialog=document.querySelector('dialog');
  dialog.showModal=()=>{dialog.open=true;};
  dialog.close=()=>{dialog.open=false;dialog.dispatchEvent(new Event('close'));};
  const get=selector=>dialog.querySelector(selector);
  get('textarea').select=()=>{};
  const action=key=>get('[data-publish-action="'+key+'"]');
  const input=(name,value)=>{
    const el=get('input[name='+name+']');el.value=value;el.dispatchEvent(new Event('input'));
  };
  const check=(index,checked=true)=>{
    const el=get('input[value=book-'+index+']');el.checked=checked;el.dispatchEvent(new Event('change'));
  };
  return {controller,calls,copies,dialog,get,action,input,check,
    locale:code=>{locale=code;controller.relabel();},
    switchOwner:()=>{owner='account:2';controller.clear();},
    start:async()=>{controller.open();await tick();}
  };
}

test('only explicit catalog selections publish, preserving order and Unicode limits across locale changes',async()=>{
  const f=setup();await f.start();
  assert.equal(f.dialog.querySelectorAll('input[type=checkbox]').length,25);
  assert.doesNotMatch(f.dialog.textContent,/Secret upload|secret-place|unshared/);
  assert.ok(f.action('preview').disabled);
  f.input('title','    ');f.check(2);f.check(0);assert.ok(f.action('preview').disabled);
  f.input('title','😀'.repeat(65));assert.ok(f.action('preview').disabled);
  f.input('title','😀'.repeat(64));f.input('byline','N'.repeat(41));assert.ok(f.action('preview').disabled);
  f.input('byline','\u202e');assert.ok(f.action('preview').disabled);
  f.input('byline','');
  const title=f.get('[name=title]');
  for(const [code,text] of [['zh-Hans','预览与排序'],['zh-Hant','預覽與排序'],['ja','プレビューと並べ替え'],['en','Preview & arrange']]){
    f.locale(code);assert.equal(f.action('preview').textContent,text);
    assert.equal(f.get('[name=title]'),title);assert.equal(title.value,'😀'.repeat(64));
  }
  assert.equal(f.calls.length,1);
  f.action('preview').click();
  const first=f.get('li .sp-cover');
  assert.equal(first.dataset.id,'book-2');
  f.action('later').click();
  assert.equal(f.get('li .sp-cover').dataset.id,'book-0');
  assert.equal(f.get('li:last-child .sp-cover'),first,'sorting keeps the original cover');
  f.action('publish').click();f.action('publish').click();await tick();
  assert.deepEqual(f.calls,[[endpoint,undefined],[endpoint,{title:'😀'.repeat(64),byline:'',ids:['book-0','book-2']}]]);
  assert.equal(f.get('a').href,origin+'/shelf.html?id='+id);
  f.action('copy').click();await tick();f.action('embed').click();await tick();
  assert.equal(f.copies[0],f.get('a').href);
  assert.ok(f.copies[1].includes(origin+'/shelf-embed.html?id='+id));
  assert.doesNotMatch(f.copies.join(''),/account|passage|secret|😀/);
  f.action('create').click();assert.equal(f.get('[name=title]').value,'');
  assert.equal(f.get('input[value=book-0]').checked,false);
});

test('selection limit, local search, and return from preview maintain the working set',async()=>{
  const f=setup();await f.start();
  f.input('title','A list');
  for(let i=0;i<24;i++)f.check(i);
  assert.ok(f.get('input[value=book-24]').disabled);
  f.check(24);f.check(6,false);assert.equal(f.get('input[value=book-24]').disabled,false);
  const search=f.get('input[type=search]');search.value='writer 7';search.dispatchEvent(new search.ownerDocument.defaultView.Event('input'));
  assert.equal(f.dialog.querySelectorAll('.sp-choice:not([hidden])').length,1);
  f.action('preview').click();
  assert.equal(f.dialog.querySelectorAll('li').length,23);
  f.action('remove').click();f.action('back').click();
  assert.equal(f.get('input[type=search]').value,'writer 7');
  assert.equal(f.get('input[value=book-0]').checked,false);
  f.action('cancel').click();f.action('back').click();
  assert.equal(f.get('[name=title]').value,'A list');assert.equal(f.calls.length,1);
});

test('editing keeps the same link and revocation needs an explicit second action with the latest revision',async()=>{
  const f=setup({projects:[project]});await f.start();
  const before=f.get('a').href;
  f.action('edit').click();f.input('title','<img src=x>');f.check(1,false);
  f.action('preview').click();f.action('update').click();await tick();
  assert.deepEqual(f.calls[1][1],{id,revision:3,title:'<img src=x>',byline:'N',ids:['book-2']});
  assert.equal(f.get('a').href,before);assert.equal(f.get('img'),null);
  f.action('revoke').click();assert.equal(f.calls.length,2);
  f.action('cancel').click();assert.equal(f.get('a').href,before);
  f.action('revoke').click();f.action('revoke').click();await tick();
  assert.deepEqual(f.calls[2][1],{id,revision:4,revoke:true});assert.equal(f.get('a'),null);
  assert.ok(f.action('create'));
});

test('owner reset clears published entries, manual clipboard fallback and stale requests',async()=>{
  const f=setup({projects:[project],copy:async()=>{throw Error();}});await f.start();
  f.action('copy').click();await tick();assert.equal(f.get('textarea').value,f.get('a').href);
  f.switchOwner();assert.equal(f.dialog.open,false);assert.equal(f.get('textarea').value,'');
  assert.doesNotMatch(f.dialog.textContent,/Reading table/);
  const pending=Promise.withResolvers();
  const g=setup({respond:()=>pending.promise});g.controller.open();g.switchOwner();
  pending.resolve({projects:[project]});await tick();assert.equal(g.get('a'),null);
});

test('a stale edit cannot overwrite another revision and can reload current projects',async()=>{
  const f=setup({respond:data=>{if(data)throw Object.assign(Error(),{status:409});return {projects:[project]};}});
  await f.start();f.action('edit').click();f.action('preview').click();f.action('update').click();await tick();
  assert.equal(f.action('update'),null);f.action('reload').click();await tick();
  assert.equal(f.get('a').textContent,project.title);
  assert.equal(f.calls.length,3);
});

test('a late publish result cannot reopen a cleared dialog or populate the next owner’s list',async()=>{
  const pending=Promise.withResolvers();
  const f=setup({respond:data=>data?pending.promise:{projects:[]}});
  await f.start();f.input('title','Old draft');f.check(3);f.action('preview').click();f.action('publish').click();
  f.switchOwner();await f.start();f.input('title','New draft');
  pending.resolve({project});await tick();
  assert.equal(f.get('a'),null);assert.equal(f.get('[name=title]').value,'New draft');
  assert.equal(f.dialog.hasAttribute('aria-busy'),false);
});

test('an unavailable edition cannot silently disappear in an edit or expose an upload',async()=>{
  const f=setup({projects:[{...project,ids:['private-1','book-2']}]});
  await f.start();f.action('edit').click();
  assert.doesNotMatch(f.dialog.textContent,/Secret upload/);assert.ok(f.action('preview').disabled);
  f.action('remove').click();f.action('preview').click();f.action('update').click();await tick();
  assert.deepEqual(f.calls[1][1].ids,['book-2']);
});

test('cancel and backdrop avoid losing an edited title, including text dragged off the dialog',async()=>{
  const f=setup();await f.start();f.input('title','Draft');
  const Event=f.dialog.ownerDocument.defaultView.Event;
  f.dialog.getBoundingClientRect=()=>({top:10,left:10,right:100,bottom:100});
  const outside=type=>Object.assign(new Event(type,{bubbles:true}),{clientX:2,clientY:10});
  f.get('[name=title]').dispatchEvent(outside('pointerdown'));f.dialog.dispatchEvent(outside('click'));
  assert.equal(f.action('discard'),null);
  f.dialog.dispatchEvent(outside('pointerdown'));f.dialog.dispatchEvent(outside('click'));
  f.action('back').click();assert.equal(f.get('[name=title]').value,'Draft');
  f.dialog.dispatchEvent(new Event('cancel',{cancelable:true}));f.action('discard').click();
  assert.equal(f.dialog.open,false);assert.equal(f.calls.length,1);
});

test('project URLs are host-bound, independent of library queries, and reject unsafe IDs',()=>{
  const links=publicShelfLinks(origin+'/library?scope=private#notes',id);
  assert.equal(links.url,origin+'/shelf.html?id='+id);assert.equal(links.embedUrl,origin+'/shelf-embed.html?id='+id);
  for(const invalid of ['','" onload="bad','a'.repeat(65),id+'/other',id+'?x=1'])assert.equal(publicShelfLinks(origin,invalid),null);
  for(const invalid of ['javascript:alert(1)','https://x:y@site.test','https://bad"host.example','null'])assert.equal(publicShelfLinks(invalid,id),null);
});

test('library owns the entry, module loading and authenticated requests',async()=>{
  const portal=await readFile(new URL('../app/portal.js',import.meta.url),'utf8');
  assert.match(portal,/url==='\/api\/shelf-projects'.*'X-Reader-Owner':ticket\.owner/);
  assert.match(portal,/publishTrigger\.hidden=!session\?\.user\?\.id/);
  assert.match(portal,/import\('\.\/shelf-publish\.mjs'\)/);
  assert.match(portal,/function clearPrivateUI[\s\S]*?shelfPublish\?\.clear\(\)/);
});
