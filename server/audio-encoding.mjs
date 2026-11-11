import {setImmediate} from 'node:timers/promises';
import {Mp3Encoder} from '@breezystack/lamejs';
import {audioError} from './audio-content.mjs';

// Encoding belongs in the cache identity, separately from the provider's model.
export const geminiAudioEncoding='mp3-24000-mono-64kbps-v1';
const invalid=()=>audioError('声音格式无效，没有开始播放。',502,'invalid_audio');
export function geminiPcm(bytes){
 if(!Buffer.isBuffer(bytes)||bytes.length<46||bytes.length>4000000||bytes.toString('ascii',0,4)!=='RIFF'||bytes.toString('ascii',8,12)!=='WAVE'||bytes.readUInt32LE(4)!==bytes.length-8)throw invalid();
 let format=false,pcm,offset=12;
 while(offset+8<=bytes.length){
  const tag=bytes.toString('ascii',offset,offset+4),size=bytes.readUInt32LE(offset+4),start=offset+8,end=start+size;
  if(end>bytes.length)throw invalid();
  if(tag==='fmt '){if(format||size<16||bytes.readUInt16LE(start)!==1||bytes.readUInt16LE(start+2)!==1||bytes.readUInt32LE(start+4)!==24000||bytes.readUInt32LE(start+8)!==48000||bytes.readUInt16LE(start+12)!==2||bytes.readUInt16LE(start+14)!==16)throw invalid();format=true;}
  if(tag==='data'){if(pcm||!size||size%2)throw invalid();pcm=bytes.subarray(start,end);}
  offset=end+(size%2);
 }
 if(!format||!pcm||offset!==bytes.length)throw invalid();
 return pcm;
}

export async function encodeGeminiWave(bytes,{signal}={}){
 signal?.throwIfAborted();const pcm=geminiPcm(bytes),encoder=new Mp3Encoder(1,24000,64),parts=[];let total=0;
 const append=part=>{if(!part.length)return;total+=part.length;if(total>4000000)throw invalid();parts.push(Buffer.from(part));};
 for(let offset=0,blocks=0;offset<pcm.length;offset+=2304,blocks++){
  if(blocks%32===0){await setImmediate();signal?.throwIfAborted();}
  const samples=new Int16Array(Math.min(1152,(pcm.length-offset)/2));
  for(let i=0;i<samples.length;i++)samples[i]=pcm.readInt16LE(offset+i*2);
  append(encoder.encodeBuffer(samples));
 }
 signal?.throwIfAborted();append(encoder.flush());signal?.throwIfAborted();
 const output=Buffer.concat(parts,total);
 if(output.length<100||output[0]!==0xff||(output[1]&0xe0)!==0xe0)throw invalid();
 return output;
}
