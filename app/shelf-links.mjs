// Public URLs carry a single opaque project key, never the library's query,
// reader position, account identifiers or any author-supplied HTML.
export function publicShelfLinks(origin,id){
  if(typeof id!=='string'||!/^[A-Za-z0-9_-]{22,64}$/.test(id))return null;
  let base;
  try{base=new URL(origin);}catch{return null;}
  if(!['https:','http:'].includes(base.protocol)||base.username||base.password||/["'&<>]/.test(base.origin))return null;
  const url=new URL('/shelf.html?id='+id,base.origin).href;
  const embedUrl=new URL('/shelf-embed.html?id='+id,base.origin).href;
  const iframe='<iframe src="'+embedUrl+'" title="Leafhour" width="100%" height="420" loading="lazy" referrerpolicy="no-referrer" style="border:0"></iframe>';
  return {url,embedUrl,iframe};
}
