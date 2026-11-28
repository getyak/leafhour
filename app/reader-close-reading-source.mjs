const aliceEdition='01b38ea4c710a84bc18d0bd41271a5a1a92b94e97b2812f4dece97d4a694725e';
export const watchQuote='took a watch out of its waistcoat-pocket';

export function uniqueQuoteRange(text,quote){
  if(typeof text!=='string'||!quote)return null;
  const start=text.indexOf(quote);
  return start>=0&&start===text.lastIndexOf(quote)?{start,end:start+quote.length}:null;
}

export function hasCloseReading(book,passage){
  return book?.bookId==='gutenberg-alice'&&book.visibility==='public'&&book.contentVersion===aliceEdition&&
    passage?.id==='01b38ea4c710a84b-p00010'&&passage.chapterId==='ch01'&&!!uniqueQuoteRange(passage.original,watchQuote);
}
