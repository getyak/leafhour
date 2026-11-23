import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {createRequire} from 'node:module';
const {validatePayload}=createRequire(import.meta.url)('../infra/supabase/restore-object.cjs');
const hash='a'.repeat(64),uuid='12345678-1234-4123-8123-123456789abc';
const bytes=Buffer.from('A bounded migration fixture.');
function payload(name){
 const md5=createHash('md5').update(bytes).digest('hex');
 return {row:{id:uuid,bucket_id:'reader-originals',name,version:uuid,metadata:{size:bytes.length,eTag:md5,mimetype:'text/plain',cacheControl:'no-cache'}},
  size:bytes.length,md5,sha256:createHash('sha256').update(bytes).digest('hex'),sourceBase64:bytes.toString('base64')};
}
test('the reviewed backend accepts originals, actual chunk keys and upload reservations',()=>{
 for(const name of ['originals/'+hash,'originals/'+hash+'/parts/'+hash,'uploads/'+hash+'/'+uuid])assert.equal(validatePayload(payload(name)).size,bytes.length);
});
test('paths, buckets and mismatched bytes fail before the backend is loaded',()=>{
 for(const name of ['../'+hash,'originals/../../'+hash,'originals/'+hash+'/%2e%2e','uploads/'+hash+'/../../x'])assert.throws(()=>validatePayload(payload(name)));
 const bad=payload('originals/'+hash);bad.row.bucket_id='another-bucket';assert.throws(()=>validatePayload(bad));
 const corrupt=payload('originals/'+hash);corrupt.sourceBase64=Buffer.alloc(bytes.length).toString('base64');assert.throws(()=>validatePayload(corrupt));
 const version=payload('originals/'+hash);version.row.version='../another';assert.throws(()=>validatePayload(version));
});
