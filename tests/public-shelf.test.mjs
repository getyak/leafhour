import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {parseHTML} from 'linkedom';
import {mountPublicShelf,publicProject,shelfId} from '../app/public-shelf.mjs';
import {books} from '../app/public-shelf-catalog.mjs';
import {publicShelfLinks} from '../app/shelf-links.mjs';

const id='YTRy2m0etJ42ld_cSs-RulQHPQfRoxlC';
const origin='https://reading.example';
const project={id,title:'A garden in winter',byline:'Xin',ids:['gutenberg-walden','gutenberg-alice']};
const html=await Promise.all(['shelf','shelf-embed'].map(name=>readFile(new URL('../app/'+name+'.html',import.meta.url),'utf8')));
const tick=()=>new Promise(resolve=>setImmediate(resolve));

async function fixture(t,{embed=false,search='?id='+id,language='en-US',nav={},respond=()=>Response.json({project})}={}){
  const {window,document}=parseHTML(html[Number(embed)]);
  const requests=[];
  const request=async(url,options)=>{requests.push({url,options});return respond(requests.length);};
  const get=key=>document.getElementById(key);
  const controller=mountPublicShelf({document,window,location:{origin,search},navigator:{language,...nav},request});
  t.after(()=>controller.dispose());
  await controller.ready;
  return {window,document,requests,get,click:async key=>{get(key).click();await tick();}};
}

test('both anonymous entry points load local assets without account bootstrap, inline handlers or referrer disclosure',()=>{
  for(const source of html){
    const {document}=parseHTML(source);
    assert.equal(document.querySelector('meta[name="referrer"]').content,'no-referrer');
    assert.match(document.querySelector('meta[name="robots"]').content,/noindex/);
    assert.deepEqual([...document.scripts||document.querySelectorAll('script')].map(script=>script.src),['/public-shelf.mjs']);
    assert.ok(document.querySelector('link[href="/typography.css"]'));
    assert.ok(document.querySelector('link[href="/interface-tokens.css"]'));
    assert.ok(document.querySelector('link[href="/book-binding.css"]'));
    assert.doesNotMatch(source,/https?:\/\/|on(?:click|error)=|<style|style="/i);
  }
});

test('only one canonical public project key is accepted; invalid keys never touch the network',async t=>{
  for(const length of [22,64])assert.equal(shelfId('?id='+'a'.repeat(length)),'a'.repeat(length));
  for(const search of ['', '?id=bad','?id='+'a'.repeat(65),'?id='+id+'&id='+id,'?snapshot='+id,'?id='+id+'&snapshot=books','?id='+id+'/other']){
    assert.equal(shelfId(search),null);
    const {requests,get}=await fixture(t,{search});
    assert.equal(requests.length,0);
    assert.ok(get('shelf').hidden);
    assert.ok(get('retry').hidden);
    assert.match(get('message').textContent,/invalid/);
  }
});

test('shared books must all be unique, known current editions, with bounded plain metadata',()=>{
  const valid=row=>publicProject({project:{...project,...row}},id);
  assert.equal(valid({ids:books.slice(0,24).map(book=>book.id)}).books.length,24);
  assert.equal(valid({ids:project.ids.slice(0,1),byline:''}).books.length,1);
  assert.equal(valid({title:'月'.repeat(64)}).title.length,64);
  for(const row of [
    {id:id+'Z'},{ids:[]},{ids:books.slice(0,25).map(book=>book.id)},{ids:[...project.ids,project.ids[0]]},
    {ids:['private-file']},{ids:['__proto__']},{ids:[{id:project.ids[0]}]},{title:'\ntext'},{title:' '},
    {title:'a'.repeat(65)},{byline:'x'.repeat(41)},{byline:'\u202etext'},{byline:'\ud800'}
  ])assert.equal(valid(row),null,JSON.stringify(row));
});

test('public display fetches once anonymously and renders ordered local bindings and text, never remote HTML',async t=>{
  const title='<svg onload=alert(1)>',byline='<img src=x>';
  const {get,document,requests}=await fixture(t,{respond:()=>Response.json({project:{...project,title,byline,ownerId:'private-owner',cover:'https://wrong.example/'}})});
  assert.equal(requests.length,1);
  assert.equal(requests[0].url,'/api/shelf-projects/'+id);
  const {options}=requests[0];
  assert.deepEqual([options.method,options.credentials,options.cache,options.referrerPolicy,options.redirect],
    ['GET','omit','no-store','no-referrer','error']);
  assert.equal(get('shelf-title').textContent,title);
  assert.equal(get('byline').textContent,byline);
  assert.equal(document.querySelector('#shelf-title svg,#byline img'),null);
  assert.doesNotMatch(document.body.textContent,/private-owner|wrong\.example/);
  const links=[...get('books').querySelectorAll('a')];
  assert.deepEqual(links.map(link=>link.getAttribute('href')),project.ids.map(key=>'/read?book='+key));
  for(const [index,link] of links.entries()){
    assert.equal(link.getAttribute('referrerpolicy'),'no-referrer');
    assert.match(link.rel,/noreferrer/);
    const image=link.querySelector('img');
    assert.ok(image.srcset.includes(books.find(book=>book.id===project.ids[index]).cover));
    assert.ok(link.querySelector('h2').textContent);
  }
});

test('the language picker updates titles and controls in place without fetching a personal preference',async t=>{
  const {window,get,requests,document}=await fixture(t,{language:'zh-HK'});
  const select=get('language');
  assert.equal(document.documentElement.lang,'zh-Hant');
  for(const [code,expected] of [['zh-Hans','爱丽丝梦游仙境'],['zh-Hant','愛麗絲夢遊仙境'],['ja','不思議の国のアリス'],['en','Alice’s Adventures in Wonderland']]){
    Array.from(select.options).find(option=>option.value===code).selected=true;
    select.dispatchEvent(new window.Event('change'));
    assert.equal(document.documentElement.lang,code);
    assert.equal(get('books').querySelectorAll('h2')[1].textContent,expected);
    assert.equal(get('shelf-title').textContent,project.title);
  }
  assert.equal(requests.length,1);
});

test('embed has no share actions or preference controls, and opens the full page and reading destinations separately',async t=>{
  const {get,window,click}=await fixture(t,{embed:true,language:'ja'});
  assert.equal(get('share'),null);assert.equal(get('language'),null);assert.equal(get('manual'),null);
  assert.equal(get('open-shelf').href,origin+'/shelf.html?id='+id);
  for(const link of [get('open-shelf'),...get('books').querySelectorAll('a')]){
    assert.equal(link.target,'_blank');
    const rel=link.rel.split(/\s+/);
    assert.ok(rel.includes('noreferrer'));assert.ok(rel.includes('noopener'));
  }
  const rail=get('books'),steps=[];
  Object.defineProperties(rail,{clientWidth:{value:140},scrollWidth:{value:270}});
  rail.scrollBy=values=>steps.push(values.left);
  Object.defineProperty(rail.children[0],'offsetLeft',{value:20});
  Object.defineProperty(rail.children[1],'offsetLeft',{value:150});
  window.dispatchEvent(new window.Event('resize'));
  assert.equal(get('previous').disabled,true);assert.equal(get('next').disabled,false);
  await click('next');rail.scrollLeft=130;rail.dispatchEvent(new window.Event('scroll'));
  assert.equal(get('next').disabled,true);
  await click('previous');assert.deepEqual(steps,[130,-130]);
});

test('copy, embed and native sharing send only the canonical URL or fixed embed code, never project HTML',async t=>{
  const shared=[],copied=[];
  const {click,get}=await fixture(t,{nav:{share:async data=>shared.push(data),clipboard:{writeText:async text=>copied.push(text)}}});
  const links=publicShelfLinks(origin,id);
  await click('copy-link');await click('copy-embed');await click('share');
  assert.deepEqual(copied,[links.url,links.iframe]);
  assert.doesNotMatch(copied[1],/Xin|garden/);
  assert.match(copied[1],/referrerpolicy="no-referrer"/);
  assert.deepEqual(shared,[{title:project.title,url:links.url}]);
  assert.ok(get('manual').hidden);
});

test('cancelling share does not overwrite the clipboard; denied copy offers selectable, dismissible text',async t=>{
  let attempts=0;
  const {click,get}=await fixture(t,{nav:{share:async()=>{throw new DOMException('Cancel','AbortError');},clipboard:{writeText:async()=>{attempts++;throw Error('Denied');}}}});
  await click('share');assert.equal(attempts,0);
  await click('copy-embed');
  assert.equal(get('manual').hidden,false);
  assert.equal(get('copy-value').value,publicShelfLinks(origin,id).iframe);
  await click('close');
  assert.equal(get('manual').hidden,true);
  assert.equal(get('copy-value').value,'');
  const unsupported=await fixture(t);
  await unsupported.click('share');
  assert.equal(unsupported.get('copy-value').value,publicShelfLinks(origin,id).url);
});

test('network failure is retryable; restored pages revalidate and clear revoked projects and stale sharing data',async t=>{
  const {get,window,click,document}=await fixture(t,{respond:n=>n===1?new Response('',{status:503}):n===2?Response.json({project}):new Response('',{status:404})});
  assert.equal(get('retry').hidden,false);
  await click('retry');
  assert.equal(get('shelf').hidden,false);
  await click('copy-link');
  assert.equal(get('manual').hidden,false);
  window.dispatchEvent(new window.Event('pagehide'));
  assert.equal(get('books').children.length,0);
  assert.equal(get('copy-value').value,'');
  window.dispatchEvent(Object.assign(new window.Event('pageshow'),{persisted:true}));
  await tick();
  assert.equal(get('shelf').hidden,true);
  assert.equal(get('retry').hidden,true);
  assert.match(get('message').textContent,/no longer shared/);
  assert.ok(!document.title.includes(project.title));
});
