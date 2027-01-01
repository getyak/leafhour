import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFile} from 'node:fs/promises';
import {parse} from 'acorn';
import {fixture,Element} from './annotation-dom-fixture.mjs';
import * as workspace from '../app/library-workspace.mjs';
import {LIBRARY_CHAT_VERSION} from '../app/library-chat-context.mjs';
import {getUiLocale,requestUiRoute,t} from '../app/ui-locale.mjs';
import {
  annotationReflection,answerReflection,filterReflections,mountReflections,noteReflection,
  reflectionHref,reflectionIndex,reflectionsMarkdown,sameReflection,selectionReflection
} from '../app/reading-reflections.mjs';

const book={bookId:'book',contentVersion:'v1',title:'The river'};
const part={passageId:'p1',text:'The river flows.',language:'en',start:0,end:16,layer:'original'};
const selection={...book,parts:[part]};
const passage=selectionReflection(selection);
const turn={id:'answer-1',text:'What changed?',passageId:'unverified',answer:{summary:'An earlier explanation.'}};
const item={...answerReflection(turn,book),id:'reflection-1',createdAt:'2026-11-03T10:00:00Z',revisit:true,origin:'user',text:'I had a hunch.',
  entries:[{id:'entry-1',text:'Now I see the tide.',origin:'user',createdAt:'2026-12-05T09:00:00Z'}]};
const tick=()=>new Promise(resolve=>setImmediate(resolve));

test('capture keeps the selected answer apart from the prompt, book quote and reader words',()=>{
  const answer=answerReflection({...turn,quote:selection},book,'earlier explanation');
  assert.deepEqual(answer,{bookId:'book',contentVersion:'v1',sourceKind:'answer',sourceId:turn.id,question:turn.text,excerpt:'earlier explanation',
    quote:part.text,passageId:part.passageId,sourceLayer:'original'});
  assert.equal(sameReflection(answer,answerReflection({...turn,quote:selection},book,'earlier explanation')),true);
  assert.equal(sameReflection(answer,item),false);
  assert.equal(sameReflection(passage,{...passage,contentVersion:'v2'}),false);
  assert.equal(sameReflection(passage,{...passage,sourceLayer:'interpretive'}),false);
  assert.equal(selectionReflection({...selection,id:'highlight-1'}).sourceKind,'highlight');
  assert.equal(item.passageId,undefined,'an uncited answer cannot inherit a reader position');
  const other={...part,bookId:'other',quote:'Different book.'};
  assert.equal(answerReflection({...turn,answer:{...turn.answer,sourceRefs:[other]}},book).quote,undefined);
  const cited=answerReflection({...turn,answer:{...turn.answer,sourceRefs:[{...other,bookId:'book',quote:part.text}]}},book);
  assert.equal(cited.passageId,'p1');assert.equal(cited.quote,part.text);
  const account=answerReflection({...turn,contentVersion:LIBRARY_CHAT_VERSION,answer:{...turn.answer,sourceRefs:[{...other,bookId:'book'}]}},book);
  assert.equal(account.contentVersion,book.contentVersion,'account conversation IDs never become book versions');
  assert.equal(reflectionHref(cited,book),'/read?book=book&passage=p1&contentVersion=v1&layer=original');
  assert.equal(reflectionHref(cited,{...book,contentVersion:'new'}),'');
});

test('reader and saved AI notebook excerpts resolve to the same private snapshot',async()=>{
  const message={id:'m1',origin:'ai',body:'An interpretation.'};
  const thread={id:'t1',quote:selection,messages:[{origin:'user',body:turn.text},message]};
  const captured=await annotationReflection(thread,message);
  const note=noteReflection({...book,id:createHash('sha256').update(JSON.stringify([thread.id,message.id])).digest('hex'),
    kind:'annotation',text:message.body,quote:part.text,passageId:'p1',quoteOrigin:'original'});
  assert.equal(captured.question,turn.text);assert.equal(captured.quote,part.text);
  assert.ok(sameReflection(captured,note));
  const comment=noteReflection({...book,kind:'comment',id:'comment-1',text:'I disagree.',quote:part.text});
  assert.equal(comment.excerpt,'I disagree.');assert.equal(comment.quote,part.text);
});

test('search reaches dated additions and saved quotes, Markdown includes history with optional AI excerpts',async()=>{
  const prior=getUiLocale();
  try{
    for(const locale of ['zh-Hans','zh-Hant','ja','en']){
      await requestUiRoute(locale);
      const source={...item,quote:part.text,passageId:'p1'};
      assert.deepEqual(filterReflections([source],{query:'TIDE'}),[source]);
      assert.deepEqual(filterReflections([source],{query:'river'}),[source]);
      assert.deepEqual(filterReflections([{...source,revisit:false}],{revisit:true}),[]);
      const output=reflectionsMarkdown([source],{title:()=>book.title});
      for(const value of [t('reflection.title'),turn.text,turn.answer.summary,item.text,item.entries[0].text,item.createdAt,item.entries[0].createdAt,part.text,'contentVersion=v1'])assert.ok(output.includes(value),value);
      const noAI=reflectionsMarkdown([source],{includeAI:false,book:()=>({...book,contentVersion:'new'})});
      assert.ok(!noAI.includes(turn.answer.summary));assert.ok(noAI.includes(turn.text));
      assert.ok(noAI.includes(t('notebook.sourceUnavailable')));assert.ok(!noAI.includes('/read?'));
      assert.ok(reflectionsMarkdown([{...source,excerpt:'<script>danger</script>'}]).includes('\\<script\\>'));
    }
  }finally{await requestUiRoute(prior);}
});

function harness(api){
  const {document}=fixture('<body><button></button></body>');
  const values=new Map(),storage={getItem:key=>values.get(key),setItem:(key,value)=>values.set(key,value),removeItem:key=>values.delete(key)};
  const find=selector=>document.querySelector(selector);
  const click=selector=>find(selector).dispatchEvent(new Event('click'));
  const write=text=>{const editor=find('textarea');editor.value=text;editor.dispatchEvent(new Event('input'));};
  let account='one';
  const reflections=mountReflections({document,api,getAccount:()=>account,getBooks:()=>[book],storage});
  return {document,find,click,write,values,reflections,adopt:user=>{account=user;reflections.clear();}};
}

test('retry reuses request IDs, interrupted additions stay account scoped, reopening never duplicates a saved mark',async t=>{
  // The repository DOM fixture omits this standard DOM operation.
  const replaceWith=Object.getOwnPropertyDescriptor(Element.prototype,'replaceWith');
  if(!replaceWith)Element.prototype.replaceWith=function(next){this.after(next);this.remove();};
  t.after(()=>{if(!replaceWith)delete Element.prototype.replaceWith;});
  let saved=null;
  const calls=[];
  const env=harness(async(path,body)=>{
    if(!body){assert.equal(path,'/api/library/reflections?bookId=book');return {items:saved?[saved]:[]};}
    calls.push(body);if(calls.filter(row=>row.action===body.action).length===1)throw Error('No receipt');
    if(body.action==='create')saved={...body,origin:"user",createdAt:item.createdAt,entries:[]};
    if(body.action==='append')saved={...saved,entries:[{...item.entries[0],id:body.id,text:body.text}]};
    return {item:saved};
  });
  const {reflections,find,click,write,adopt,values}=env;
  await reflections.capture(passage);
  assert.equal(find('dialog'),null);
  const marked=await reflections.capture(passage);
  assert.equal(find('dialog'),null);
  reflections.show(marked);await tick();
  assert.equal(find('a').rel,'noopener');assert.equal(find('a').referrerPolicy,'same-origin');
  assert.equal(calls[0].id,calls[1].id);assert.equal(calls[1].text,'');assert.equal(calls[1].revisit,true);
  write('Private draft');click('.primary');await tick();
  assert.equal(find('textarea').value,'Private draft');adopt('two');
  reflections.show(saved);await tick();assert.equal(find('textarea').value,'');
  adopt('one');reflections.show(saved);await tick();assert.equal(find('textarea').value,'Private draft');
  click('.primary');await tick();assert.equal(calls[2].id,calls[3].id);assert.equal(values.size,0);
  assert.equal(find('.reflection-history').open,true);
  click('.reflection-close');await reflections.capture(passage);
  assert.equal(find('dialog'),null);reflections.show(saved);await tick();
  assert.equal(calls.length,4);assert.equal(find('.reflection-history').open,true);
  assert.equal(find('.reflection-text').textContent,'Private draft');reflections.clear();
});

test('marking twice shares one write without opening a dialog',async()=>{
  let release,reads=0,posts=0;
  const env=harness(async(path,body)=>{
    if(!body){reads++;return new Promise(resolve=>{release=resolve;});}
    posts++;return {item:{...item,...body}};
  });
  env.reflections.capture(passage);assert.equal(env.find('dialog'),null);
  env.reflections.capture(passage);assert.equal(env.find('dialog'),null);
  release({items:[]});await tick();
  assert.equal(reads,1);assert.equal(posts,1);assert.equal(env.find('dialog'),null);
});

test('an owner switch while loading drops the pending capture before any write',async()=>{
  let release,posts=0;
  const env=harness((path,body)=>{if(body)posts++;return new Promise(resolve=>{release=resolve;});});
  env.reflections.capture(passage);env.adopt('two');release({items:[]});await tick();
  assert.equal(posts,0);assert.equal(env.find('dialog'),null);
});

test('the actual shelf renders owned books by default and only public books in community, preserving the complete inventory',async()=>{
  const source=await readFile(new URL('../app/portal.js',import.meta.url),'utf8');
  const {body}=parse(source,{ecmaVersion:'latest',sourceType:'module'});
  const decl=body.find(node=>node.id?.name==='renderBooks');
  const {document}=fixture('<body><section id="empty-shelf"><h2></h2><p></p></section></body>');
  const nodes=new Map(),$=id=>document.getElementById(id)||nodes.get(id)||nodes.set(id,document.createElement('div')).get(id);
  let scope='all',visible=[];
  const books=[{bookId:'private',visibility:'private',inMyShelf:true},{bookId:'added',visibility:'public',inMyShelf:true},{bookId:'catalog',visibility:'public',inMyShelf:false}];
  const deps={...workspace,t,$,document,books,isLibrary:true,session:{user:{id:'test'}},bootstrapped:true,personalizationPending:false,bookCoverSearchText:()=>'',getOwner:()=> 'owner',
    dashboard:null,chat:null,importShelf:null,renderReadingBookmark(){},shelfControls:{read:()=>({query:'',scope}),update(){},setPending(){}},shelfList:{setItems:rows=>{visible=rows.map(b=>b.bookId);}},own(){},num:String};
  const render=new Function(...Object.keys(deps),source.slice(decl.start,decl.end)+'; return renderBooks;')(...Object.values(deps));
  render();assert.deepEqual(visible.sort(),['added','private']);
  scope='public';render();assert.deepEqual(visible.sort(),['added','catalog']);
  scope='private';render();assert.deepEqual(visible,['private']);assert.equal(books.length,3);
});

test('a just-written follow-up resolves to its notebook note before any reflection reload',()=>{
  const note={...book,kind:'comment',id:'n',key:JSON.stringify([book.bookId,'comment','n']),text:'I paused here.'};
  const first={text:'What about the pocket?',createdAt:item.createdAt};
  const projection={...first,id:'later-1',bookId:book.bookId,sourceKind:note.kind,sourceId:note.id,contentVersion:'legacy-unverified',entries:[]};
  const index=reflectionIndex([note],{recordStates:{[note.key]:{understandings:[first]}}},[]);
  assert.equal(index.linkedNote(projection),note);
  assert.equal(index.linkedNote({...projection,text:'Unrelated thought'}),undefined);
  assert.equal(index.linkedNote({...projection,bookId:'other'}),undefined);
});

test('an agent-only entry retains its author in a collection preview',async()=>{
  const env=harness(async()=>({items:[{...book,id:'agent',sourceKind:'note',text:'Another reading',origin:'agent',createdAt:item.createdAt,entries:[]}]}));
  env.reflections.review();await tick();
  assert.equal(env.find('.reflection-clue').textContent,'AI · Another reading');
  env.reflections.clear();
});
