import test from 'node:test';
import assert from 'node:assert/strict';
import {chatImageIntent} from '../server/chat-image-intent.mjs';
test('only explicit current-user requests or an image revision enable generation',()=>{
 for(const text of ['请把刚才说的场景画出来','画一幅河岸边的爱丽丝','根据上下文生成一张插画','Create an illustration of that scene','请生图'])assert.equal(chatImageIntent(text),true,text);
 for(const text of ['书里的插画有什么含义？','白兔让爱丽丝给我画一幅画。这是什么意思？','不要生成图片，只解释','Explain the image in this book','请解释如何生图','请解释这句：给我生成一张图片','我不想生成图片','Do not make an image','Do not visualize this scene','Please explain how to generate an image'])assert.equal(chatImageIntent(text),false,text);
 assert.equal(chatImageIntent('换成黄昏'),false);assert.equal(chatImageIntent('换成黄昏',{previousImage:true}),true);
 assert.equal(chatImageIntent('不要画图',{previousImage:true}),false);
 for(const text of ['不要把这个场景画出来','别帮我把场景画出来','Do not change the image, just shorten the text','Draw a conclusion from this passage','不要改成黑白','别把背景换成红色','Don’t draw an image','不要\n把这个场景画出来'])assert.equal(chatImageIntent(text,{previousImage:true}),false,text);
});
