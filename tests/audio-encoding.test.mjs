import test from 'node:test';import assert from 'node:assert/strict';
import {encodeGeminiWave,geminiPcm} from '../server/audio-encoding.mjs';
import {pcmWav} from './audio-fixture.mjs';

function wave(chunks){const body=Buffer.concat(chunks.map(([tag,data])=>{const header=Buffer.alloc(8);header.write(tag);header.writeUInt32LE(data.length,4);return Buffer.concat([header,data,...(data.length%2?[Buffer.alloc(1)]:[])]);})),header=Buffer.alloc(12);header.write('RIFF');header.writeUInt32LE(body.length+4,4);header.write('WAVE',8);return Buffer.concat([header,body]);}
const fmt=()=>pcmWav().subarray(20,36),data=()=>pcmWav().subarray(44);
test('compact output consists of complete mono 24kHz 64kbps MP3 frames with the source duration',async()=>{
 const source=pcmWav(24000),encoded=await encodeGeminiWave(source);let offset=0,frames=0;
 while(offset<encoded.length){const h=encoded.subarray(offset,offset+4);assert.equal(h.length,4);assert.equal(h[0],255);assert.equal(h[1]&0xfe,0xf2);assert.equal(h[2]>>4,8);assert.equal((h[2]>>2)&3,1);assert.equal(h[3]>>6,3);offset+=Math.floor(72*64000/24000)+((h[2]>>1)&1);frames++;}
 assert.equal(offset,encoded.length);assert.ok(frames*576/24000>=1&&frames*576/24000<1.1);assert.ok(encoded.length<source.length/4);
});
test('RIFF traversal accepts bounded extra and odd-sized padded chunks without reading them as samples',async()=>{
 const bytes=wave([['JUNK',Buffer.from('odd')],['fmt ',fmt()],['LIST',Buffer.from('metadata')],['data',data()]]);assert.deepEqual(geminiPcm(bytes),data());assert.ok((await encodeGeminiWave(bytes)).length>100);
});
test('invalid format, ambiguous data and truncated or oversized RIFF fail before encoding',async()=>{
 const wrong=fmt();wrong.writeUInt32LE(48000,4);
 const valid=pcmWav(),truncated=valid.subarray(0,-1),trailing=Buffer.concat([valid,Buffer.from('x')]);trailing.writeUInt32LE(trailing.length-8,4);
 for(const bytes of [Buffer.alloc(4000001),Buffer.alloc(45),truncated,trailing,wave([['fmt ',wrong],['data',data()]]),wave([['fmt ',fmt()],['fmt ',fmt()],['data',data()]]),wave([['fmt ',fmt()],['data',data()],['data',data()]]),wave([['data',data()]]),wave([['fmt ',fmt()],['data',Buffer.alloc(0)]]),wave([['fmt ',fmt()],['data',Buffer.from('x')]])])await assert.rejects(encodeGeminiWave(bytes),{code:'invalid_audio'});
});
test('pre-cancelled and mid-encoding cancellation returns no audio',async()=>{
 const before=new AbortController();before.abort();await assert.rejects(encodeGeminiWave(pcmWav(),{signal:before.signal}),{name:'AbortError'});
 const during=new AbortController(),pending=encodeGeminiWave(pcmWav(240000),{signal:during.signal});setTimeout(()=>during.abort(),1);await assert.rejects(pending,{name:'AbortError'});
});
