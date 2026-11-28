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

export function rabbitReadingContext(book,limit={}){
  const chapter=book?.sections?.find(section=>section.chapterId==='ch01');
  const through=chapter?.paragraphs.findIndex(passage=>passage.id===limit.passageId)??-1;
  const current=chapter?.paragraphs[through];
  if(!aliceEditionMatches(book)||typeof current?.original!=='string'||!Number.isSafeInteger(limit.end)||limit.end<1||limit.end>current.original.length)return [];
  return rabbitFacts.flatMap(fact=>{
    const index=chapter.paragraphs.findIndex(passage=>passage.id===fact.passageId);
    if(index<0||index>through)return [];
    const range=uniqueQuoteRange(chapter.paragraphs[index].original,fact.quote);
    return range&&(index<through||range.end<=limit.end)?[{...fact,...range}]:[];
  });
}
