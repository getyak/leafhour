import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createLibraryService} from '../server/library-service.mjs';
import {parseReadingFeed,createFeedReader} from '../server/reading-feeds.mjs';
import {createYouTubeReader,publicVideoAddresses} from '../server/youtube-captions.mjs';
import {transcriptSource} from '../server/transcript.mjs';
import {sourceTimeLink} from '../app/source-resources.mjs';
import {libraryShelf,deskSelection,readingBookUrl} from '../app/library-workspace.mjs';
import {parseLibraryView,writeLibraryView,libraryViewReducer} from '../app/library-view-state.mjs';

const video={url:'https://youtu.be/abcdefghijk?si=share',title:'Reading seminar',text:'WEBVTT\n\n00:01.000 --> 00:02.000\nFirst\n\n00:04.100 --> 00:06.000\nsentence.\n\n05:02.000 --> 05:04.000\nA second thought.'};
const feedUrl=new URL('https://publisher.example/index.xml');

test('desk gives unfinished passages precedence, excludes catalog dates and separates medium from state',()=>{
  const book={bookId:'gutenberg-walden',visibility:'public',createdAt:'2026-12-01'},
    article={bookId:'a',visibility:'private',source:{kind:'article',format:'md'},createdAt:'2026-11-01'},
    transcript={bookId:'b',visibility:'private',source:{kind:'transcript',format:'md'},createdAt:'2026-10-01'};
  assert.equal(deskSelection([book]).reason,'catalog');
  assert.equal(deskSelection([book,transcript,article]).featured,article);
  const pinned={...transcript,pinned:true};
  assert.equal(deskSelection([article,pinned,book]).featured,pinned);
  const reading={...book,resume:{passageId:'a/b'}};
  const books=[article,pinned,reading];
  assert.equal(readingBookUrl(deskSelection(books).featured),'/read?book=gutenberg-walden&passage=a%2Fb');
  assert.deepEqual(deskSelection(books).recent,[article,pinned]);
  assert.equal(deskSelection([{...reading,journey:{status:'finished'}}]).featured,undefined);
  const state=parseLibraryView('?medium=article&status=unread&scope=private');
  assert.deepEqual(parseLibraryView(writeLibraryView('',state)),state);
  assert.deepEqual(libraryShelf(books,state.view),[article]);
  assert.deepEqual(libraryShelf(books,{medium:'transcript',status:'reading'}),[]);
  assert.equal(libraryViewReducer(state,{type:'clear',key:'medium'}).view.medium,'all');
  assert.equal(parseLibraryView('?medium=article&medium=book').view.medium,undefined);
});

test('timed captions retain source offsets, chapters, stable passage notes and owner isolation',async t=>{
  const dataDir=await mkdtemp(path.join(tmpdir(),'leafhour-transcript-'));
  t.after(()=>rm(dataDir,{recursive:true,force:true}));
  const library=await createLibraryService({dataDir,catalogDir:null});
  const user={id:'local-test-reader'},source=transcriptSource(video);
  assert.equal(source.url,'https://www.youtube.com/watch?v=abcdefghijk');
  const {bookId}=await library.importArticle(user,source);
  const book=await library.getBook(user,bookId);
  assert.equal(book.source.kind,'transcript');
  assert.equal((await library.readingManifest(user,bookId)).source.kind,'transcript');
  assert.deepEqual(book.sections.map(s=>s.title),['00:01','05:02']);
  const [first,last]=book.sections.flatMap(s=>s.paragraphs);
  assert.equal(first.original,'First\nsentence.');
  assert.equal(last.source.startSeconds,302);
  for(const p of [first,last])assert.equal(source.bytes.toString().slice(p.source.textOffset,p.source.textOffset+p.original.length),p.original);
  await library.addComment(user,bookId,{id:'note',passageId:first.id,text:'Keep this anchor.'});
  const repeated=await library.importArticle(user,transcriptSource({...video,url:source.url+'&t=9',text:'Changed.'}));
  assert.equal(repeated.status,'existing');
  assert.equal((await library.records(user,bookId)).comments[0].passageId,first.id);
  await assert.rejects(library.getBook({id:'other'},bookId),{status:404});
  await library.archiveBook(user,bookId,{baseRevision:0});
  assert.equal((await library.importArticle(user,source)).status,'archived');
});

test('only explicit video sources can link out, including multipart Bilibili videos',()=>{
  const doc={createElement:()=>({append(a){this.link=a;}})};
  const bili=transcriptSource({...video,url:'https://www.bilibili.com/video/BV1xx411c7mD/?p=3',text:'1\r\n00:00:09,001 --> 00:00:10,001\r\nHello.'});
  assert.equal(bili.extracted.pages[0].blocks[0].startSeconds,9);
  assert.equal(sourceTimeLink(doc,bili.url,9).link.href,'https://www.bilibili.com/video/BV1xx411c7mD/?p=3&t=9');
  assert.equal(sourceTimeLink(doc,transcriptSource(video).url,13).link.href,'https://www.youtube.com/watch?v=abcdefghijk&t=13s');
  assert.equal(sourceTimeLink(doc,'https://www.youtube.com.evil.example/watch',1),null);
  assert.equal(sourceTimeLink(doc,bili.url,undefined),null);
  assert.equal(transcriptSource({...video,text:'First.\n\nSecond.'}).extracted.pages[0].blocks.length,2);
  for(const patch of [{url:'https://www.youtube.com.evil.example/watch?v=abcdefghijk'},{url:'https://evil@youtube.com/watch?v=abcdefghijk'},{title:''},{text:'WEBVTT\n\n00:02.000 --> 00:00.000\nBad'}])assert.throws(()=>transcriptSource({...video,...patch}));
});

test('feed parsing keeps public article links, sorts and deduplicates without fetching entries',async()=>{
  const rss='<rss><channel><title>Letters</title><item><title>A</title><link>/a</link></item><item><title>B</title><link>/b</link><pubDate>Mon, 02 Nov 2026 12:00:00 GMT</pubDate></item><item><title>Again</title><link>/a#text</link></item><item><title>Bad</title><link>javascript:void(0)</link></item></channel></rss>';
  assert.deepEqual(parseReadingFeed(rss,feedUrl).entries.map(e=>e.url),['https://publisher.example/b','https://publisher.example/a']);
  for(const xml of ['<html/>','<!DOCTYPE rss><rss/>','<rss><channel></rss>'])assert.throws(()=>parseReadingFeed(xml,feedUrl));
  const calls=[];
  const read=createFeedReader({resolve:async host=>[{address:host==='internal.example'?'127.0.0.1':'93.184.215.14',family:4}],fetchSource:async url=>{
    calls.push(url.href);
    if(url.hostname==='publisher.example')return new Response(null,{status:302,headers:{location:'https://internal.example/'}});
    return new Response('<feed xmlns="http://www.w3.org/2005/Atom"><title>Talks</title><entry><title>One</title><link rel="alternate" href="https://youtube.com/watch?v=abcdefghijk"/></entry></feed>',{headers:{'content-type':'application/atom+xml'}});
  }});
  assert.equal((await read('https://www.youtube.com/channel/UCabcdefghijklmnopqrstuv')).entries[0].title,'One');
  await assert.rejects(read(feedUrl.href),{status:400});
  assert.deepEqual(calls,['https://www.youtube.com/feeds/videos.xml?channel_id=UCabcdefghijklmnopqrstuv',feedUrl.href]);
});

test('rolling YouTube captions drop carried lines, not repeated speech or regular SRT cues',()=>{
  const text=[
    'WEBVTT\nLanguage: en',
    '00:00:01.000 --> 00:00:02.000\n \nFirst<00:00:01.250><c> line.</c>',
    '00:00:02.000 --> 00:00:02.010\nFirst line.\n ',
    '00:00:02.010 --> 00:00:03.000\nFirst line.\nAgain<00:00:02.500><c> now.</c>',
    '00:00:03.000 --> 00:00:04.000\nAgain now.\nAgain<00:00:03.500><c> now.</c>',
    '00:00:10.000 --> 00:00:11.000\nAgain now.\nEnd.'
  ].join('\n\n');
  const rows=transcriptSource({...video,text}).extracted.pages[0].blocks;
  assert.deepEqual(rows.map(p=>[p.startSeconds,p.text]),[[1,'First line. Again now. Again now.'],[10,'Again now. End.']]);
  const regular=transcriptSource({...video,text:'1\n00:00:01,000 --> 00:00:02,000\nHi\n \n2\n00:00:02,000 --> 00:00:03,000\nHi'});
  assert.equal(regular.extracted.pages[0].blocks[0].text,'Hi\nHi');
});

test('RSS titles keep entities and intentional plain text without copying markup, scripts or tracking variants',()=>{
  const xml='<rss><channel><title><![CDATA[<b>R&amp;D</b>]]></title>'+
    '<item><title><![CDATA[<span>One</span><br>two<script>junk()</script><i hidden>noise</i>]]></title><link>/first?utm_source=x</link></item>'+
    '<item><title>Repeat</title><link>/first</link></item>'+
    '<item><title>2 &lt; 3</title><link>/math</link></item></channel></rss>';
  const feed=parseReadingFeed(xml,feedUrl);
  assert.equal(feed.title,'R&D');
  assert.deepEqual(feed.entries.map(row=>row.title),['One two','2 < 3']);
});

test('mixed YouTube DNS responses pin only public addresses and fail closed without one',async()=>{
  const special={family:6,address:'2001::1'},local={family:4,address:'127.0.0.1'},ok={family:4,address:'142.251.151.4'};
  assert.deepEqual(await publicVideoAddresses('www.youtube.com',async()=>[special,ok,local]),[ok]);
  await assert.rejects(publicVideoAddresses('i.ytimg.com',async()=>[special,local]),{status:502});
  await assert.rejects(publicVideoAddresses('example.com',async()=>[ok]),{status:502});
});

test('public YouTube metadata stays scoped, hides signed URLs and preserves native chapter boundaries',async()=>{
  const url='https://www.youtube.com/watch?v=abcdefghijk',vtt='https://www.youtube.com/api/timedtext?v=abcdefghijk&sig=SECRET';
  const formats=url=>[{ext:'vtt',url}];
  const info={availability:'public',title:'  First\nlesson ',id:'abcdefghijk',channel:'Lecturer',duration:61,language:'en',
    chapters:[{start_time:0,title:'Intro'},{start_time:4,title:'Detail'},{start_time:4,title:'Duplicate'}],
    subtitles:{zh:formats(vtt),es:formats(vtt.replace('abcdefghijk','xxxxxxxxxxx')),de:formats(vtt.replace('www.youtube.com','example.com'))},
    automatic_captions:{'en-orig':formats(vtt+'&kind=asr'),fr:formats(vtt+'&tlang=fr')}};
  const input='WEBVTT\n\n00:00.000 --> 00:01.000\n开始\n\n00:02.000 --> 00:03.000\n阅读。\n\n00:04.200 --> 00:05.000\n第二章。';
  let lookups=0,reads=0;
  const reader=createYouTubeReader({env:{LEAFHOUR_YT_DLP:'/opt/yt-dlp'},
    inspect:async(binary,value)=>{assert.equal(binary,'/opt/yt-dlp');assert.equal(value,url);lookups++;return info;},
    read:async(target,type)=>{
      if(type==='image/jpeg')throw Error('no cover');
      reads++;assert.equal(target.href,vtt);return Buffer.from(input);
    }});
  const preview=await reader.preview('a',video.url);
  assert.equal(preview.title,'First lesson');
  assert.equal(preview.chapters,2);
  assert.equal(preview.thumbnail,null);
  assert.deepEqual(preview.tracks.map(t=>t.key),['asr:en','sub:zh']);
  assert.doesNotMatch(JSON.stringify(preview),/SECRET/);
  await assert.rejects(reader.import('a',url,'asr:fr'),{status:422});
  await assert.rejects(reader.import('a',url,vtt),{status:422});
  assert.equal(reads,0);
  const source=await reader.import('a',url,'sub:zh');
  assert.equal(source.author,'Lecturer');
  assert.equal(source.captions.chapterSource,'youtube');
  const doc={createElement:()=>({append(a){this.link=a;}})};
  const time=sourceTimeLink(doc,source.url,4,{captions:source.captions,t:id=>id,getUiLocale:()=> 'en'});
  assert.equal(time.link.textContent,'YouTube · Chinese · youtube.provided · 00:04 ↗');
  assert.equal(time.link.href,url+'&t=4s');
  assert.equal(lookups,1);
  const blocks=source.extracted.pages[0].blocks;
  assert.deepEqual(blocks.map(b=>[b.headingTitle,b.text]),[['00:00 · Intro','开始阅读。'],['00:04 · Detail','第二章。']]);
  for(const b of blocks)assert.equal(source.bytes.toString().slice(b.textOffset,b.textOffset+b.text.length),b.text);
  assert.doesNotMatch(JSON.stringify(source),/SECRET/);
  await reader.preview('b',url);
  assert.equal(lookups,2);
});

test('no public track, throttling and unconfigured hosted readers never synthesize captions',async()=>{
  const info={id:'abcdefghijk',title:'Lesson',availability:'public'};
  const reader=createYouTubeReader({inspect:async()=>info,read:async()=>{throw Object.assign(Error('private details'),{status:429});}});
  assert.deepEqual((await reader.preview('a',video.url)).tracks,[]);
  await assert.rejects(reader.import('a',video.url,'sub:zh'),{status:422});
  info.subtitles={zh:[{ext:'vtt',url:'https://www.youtube.com/api/timedtext?v=abcdefghijk'}]};
  await assert.rejects(reader.import('b',video.url,'sub:zh'),{status:429,message:'YouTube captions are unavailable.'});
  info.availability='private';
  await assert.rejects(reader.preview('c',video.url),{status:422});
  await assert.rejects(createYouTubeReader({env:{}}).preview('a',video.url),{status:503});
  await assert.rejects(reader.preview('a','https://www.bilibili.com/video/BV1xx411c7mD/'),{status:422});
});
