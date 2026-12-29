// Exercise the installed MCP transport with a private, loopback-only test server.
// A shared edition must never imply a shared reading history or broader grant.
import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {Client} from '@modelcontextprotocol/sdk/client/index.js';
import {StdioClientTransport} from '@modelcontextprotocol/sdk/client/stdio.js';
import {createReaderServer} from '../server/server.mjs';

test('MCP security: per-book grants isolate private context, authorship and revocation on a shared edition',async t=>{
  const dir=await mkdtemp(path.join(tmpdir(),'leafhour-stdio-privacy-'));
  const server=await createReaderServer({
    bookPath:path.join(dir,'absent.json'),recordsPath:path.join(dir,'records.json'),
    portalDataDir:path.join(dir,'portal'),env:{},sendCode:null,translator:null,chatGenerator:null,companionGenerator:null
  });
  const clients=[];
  t.after(async()=>{
    await Promise.all(clients.map(c=>c.close()));
    server.closeAllConnections();
    await new Promise(resolve=>server.close(resolve));
    await server.portal.chat.close();
    await rm(dir,{recursive:true,force:true});
  });
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
  const origin='http://127.0.0.1:'+server.address().port;
  const {auth,library}=server.portal,owner=(await auth.localSession()).user;
  const other={id:'second-fixture-owner'};
  const [book,another]=(await library.list(owner,{metadataOnly:true})).filter(b=>b.visibility==='public');
  const {bookId,contentVersion}=book;
  const source={bookId,contentVersion,action:'create',id:'shared-id',sourceKind:'answer',question:'private question',excerpt:'private excerpt'};
  await library.reflections.change(owner,{...source,text:'first reader only'});
  await library.reflections.change(other,{...source,text:'second reader only'});
  await library.addToShelf(owner,{bookId});
  const forbidden=/private excerpt|private question|first reader only|second reader only/;
  async function connection(scopes){
    const {token,id}=await library.createGrant(owner,{bookId,scopes});
    const client=new Client({name:'reflection-scope-test',version:'1'});
    clients.push(client);
    await client.connect(new StdioClientTransport({
      command:process.execPath,args:[fileURLToPath(new URL('../server/mcp.mjs',import.meta.url))],
      env:{READER_SERVICE_URL:origin,READER_AGENT_TOKEN:token}
    }));
    return {revoke:()=>library.revokeGrant(owner,id),call:(name,args={})=>client.callTool({name,arguments:{bookId,...args}})};
  }
  async function denied(call,name,args){
    const response=await call(name,args);
    assert.equal(response.isError,true);
    assert.doesNotMatch(JSON.stringify(response),forbidden);
  }
  const read='reader_recall_reflections',create='reader_save_reflection',append='reader_append_reflection';
  const addition={id:'follow',reflectionId:source.id,text:'Agent interpretation'};
  const legacy=await connection(['content','notes','annotations','comment:write']);
  await denied(legacy.call,read);
  await denied(legacy.call,append,addition);
  const reader=await connection(['reflection:read']);
  await denied(reader.call,create,{id:'wrong',text:'wrong',contentVersion});
  await denied(reader.call,append,addition);
  await denied(reader.call,read,{bookId:another.bookId});
  await denied(reader.call,read,{ownerId:other.id});
  const writer=await connection(['reflection:write']);
  await denied(writer.call,read);
  await denied(writer.call,append,{...addition,bookId:another.bookId});
  await denied(writer.call,append,{...addition,origin:'user'});
  await denied(writer.call,create,{id:'forged',text:'test',contentVersion,sourceKind:'answer'});
  const receipt=await writer.call(append,addition);
  assert.equal(receipt.structuredContent?.saved,true);
  assert.equal(receipt.structuredContent.origin,'agent');
  assert.doesNotMatch(JSON.stringify(receipt),forbidden);
  assert.deepEqual(await writer.call(append,addition),receipt);
  await denied(writer.call,append,{...addition,text:'different text on retry'});
  const results=await reader.call(read,{origin:'user'});
  assert.equal(results.structuredContent.inMyShelf,true);
  assert.deepEqual(results.structuredContent.results.map(r=>r.text),['first reader only']);
  const page=await reader.call(read,{limit:1});
  assert.ok(page.structuredContent.nextCursor);
  await reader.revoke();
  await denied(reader.call,read,page.structuredContent.nextCursor);
  await writer.revoke();
  await denied(writer.call,append,{...addition,id:'after-revoke'});
  const own=await library.reflections.list(owner,{bookId});
  assert.equal(own.items.length,1);
  assert.deepEqual(own.items[0].entries.map(e=>[e.text,e.origin]),[[addition.text,'agent']]);
  assert.equal((await library.reflections.list(other,{bookId})).items[0].entries.length,0);
  assert.equal((await library.reflectionBook(other,bookId)).inMyShelf,false);
});
