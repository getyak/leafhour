const aliceEdition='01b38ea4c710a84bc18d0bd41271a5a1a92b94e97b2812f4dece97d4a694725e';
export const watchQuote='took a watch out of its waistcoat-pocket';

export function uniqueQuoteRange(text,quote){
  if(typeof text!=='string'||!quote)return null;
  const start=text.indexOf(quote);
  return start>=0&&start===text.lastIndexOf(quote)?{start,end:start+quote.length}:null;
}

const firstRabbitId='01b38ea4c710a84b-p00009';
const watchId='01b38ea4c710a84b-p00010';
const aliceEditionMatches=book=>book?.bookId==='gutenberg-alice'&&book.visibility==='public'&&book.contentVersion===aliceEdition;
const aliceOpening=(book,passage)=>aliceEditionMatches(book)&&passage?.chapterId==='ch01';

export function hasCloseReading(book,passage){
  return aliceOpening(book,passage)&&passage.id===watchId&&!!uniqueQuoteRange(passage.original,watchQuote);
}

const rabbitFirstQuote='a White Rabbit with pink eyes ran close by her.';
const rabbitCue=['reader-character-cue','reader.character.rabbit','openCharacter'];
const watchCues=[['reader-illustration-cue','reader.illustration.open','openIllustration'],['close-reading-marker','reader.closeReading.label','open'],rabbitCue];

export function passageReadingCues(book,passage){
  if(!aliceOpening(book,passage))return null;
  if(passage.id===watchId&&passage.original?.includes(watchQuote))return watchCues;
  return passage.id===firstRabbitId&&passage.original?.includes('White Rabbit')?[rabbitCue]:null;
}

const rabbitFacts=[
  {passageId:firstRabbitId,key:'first',quote:rabbitFirstQuote},
  {passageId:watchId,key:'watch',quote:watchQuote},
];

export function hasEncounteredRabbit(book,passageId){
  if(!aliceEditionMatches(book))return false;
  let seen=false;
  for(const {paragraphs} of book.sections||[])for(const {id} of paragraphs){
    if(id===passageId)return seen;
    if(id===firstRabbitId)seen=true;
  }
  return false;
}

function rabbitSources(book,{passageId,end}={}){
  if(!aliceEditionMatches(book))return [];
  const passages=(book.sections||[]).flatMap(section=>section.paragraphs);
  const through=passages.findIndex(passage=>passage.id===passageId);
  if(through<0)return [];
  const current=passages[through];
  if(end!==undefined&&(typeof current.original!=='string'||!Number.isSafeInteger(end)||end<1||end>current.original.length))return [];
  return rabbitFacts.flatMap(fact=>{
    const index=passages.findIndex(passage=>passage.id===fact.passageId);
    if(index<0||index>through||index===through&&end===undefined)return [];
    return [{fact,passage:passages[index],end:index===through?end:undefined}];
  });
}

export function rabbitSourcePassages(book,limit){
  return rabbitSources(book,limit).map(({fact})=>fact.passageId);
}

export function rabbitReadingContext(book,limit){
  return rabbitSources(book,limit).flatMap(({fact,passage,end})=>{
    const range=uniqueQuoteRange(passage.original,fact.quote);
    return range&&(end===undefined||range.end<=end)?[{...fact,...range}]:[];
  });
}
