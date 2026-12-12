import {publicShelfLinks} from './shelf-links.mjs';
import {pointOutside} from './interaction-craft.mjs';

const endpoint='/api/shelf-projects';
const locales=['en','zh-Hans','zh-Hant','ja'];
const labels={
  manage:['Shared shelves','已分享的书架','已分享的書架','共有中の本棚'],
  create:['New shelf','新建书架','新增書架','新しい本棚'],
  edit:['Edit','编辑','編輯','編集'],
  editing:['Edit shelf','编辑书架','編輯書架','本棚を編集'],
  title:['Shelf title (required)','书架标题（必填）','書架標題（必填）','本棚の名前（必須）'],
  byline:['Byline (optional)','署名（选填）','署名（選填）','署名（任意）'],
  search:['Find a title or author','搜索书名或作者','搜尋書名或作者','書名や著者を検索'],
  noProjects:['No shelves are shared.','暂时没有分享中的书架。','目前沒有分享中的書架。','共有中の本棚はありません。'],
  select:['Choose 1–24 catalog books. Uploads, notes and reading progress stay private.','选择 1–24 本公版书。上传的书、笔记和阅读进度不会公开。','選擇 1–24 本公版書。上傳的書、筆記與閱讀進度皆不會公開。','公開書籍から1〜24冊を選びます。アップロードした本やメモ、読書の進み具合は共有されません。'],
  visibility:['Anyone with the link can see this title, byline and book list.','拿到链接的人都能看到标题、署名和以下书目。','取得連結的人都能看到標題、署名和以下書目。','リンクを知っている人は誰でも本棚の名前、署名と以下の書籍一覧を閲覧できます。'],
  preview:['Preview & arrange','预览与排序','預覽與排序','プレビューと並べ替え'],
  back:['Back','返回','返回','戻る'],
  close:['Close','关闭','關閉','閉じる'],
  cancel:['Cancel','取消','取消','キャンセル'],
  discard:['Discard changes','放弃修改','捨棄變更','変更を破棄'],
  discardHint:['Discard this unpublished draft?','放弃这次尚未发布的修改？','捨棄這次尚未發布的變更？','未公開の変更を破棄しますか？'],
  publish:['Publish shelf','发布书架','發佈書架','本棚を公開'],
  update:['Update at same link','更新原链接','更新原連結','同じリンクで更新'],
  saved:['Shelf published.','书架已发布。','書架已發佈。','本棚を公開しました。'],
  updated:['Shelf updated. The link is unchanged.','书架已更新，链接不变。','書架已更新，連結不變。','リンクを変えずに本棚を更新しました。'],
  earlier:['Move up','上移','上移','上へ'],
  later:['Move down','下移','下移','下へ'],
  remove:['Remove','移除','移除','削除'],
  empty:['No matching catalog books.','没有匹配的公版书。','沒有符合的公版書。','一致する公開書籍がありません。'],
  missing:['A book is no longer in your library. Restore it or remove it here before updating.','有书已不在你的书房。请先恢复，或从本书架移除后再更新。','有書已不在你的書房。請先還原，或從本書架移除後再更新。','書斎にない本があります。復元するか、この本棚から外してから更新してください。'],
  unavailable:['Unavailable book','暂不可用的书','暫時無法使用的書','利用できない本'],
  invalid:['Check the title and byline for special characters or extra length.','请检查标题和署名的长度及特殊字符。','請檢查標題和署名的長度及特殊字元。','本棚の名前と署名の長さ、特殊文字をご確認ください。'],
  selected:['Selected','已选','已選','選択済み'],
  limit:['24 books selected. Remove a book to add another.','已选 24 本，移除一本后可继续添加。','已選 24 本，移除一本後可繼續新增。','24冊選択中です。追加するには1冊外してください。'],
  copy:['Copy link','复制链接','複製連結','リンクをコピー'],
  embed:['Copy embed code','复制嵌入代码','複製嵌入碼','埋め込みコードをコピー'],
  copied:['Copied.','已复制。','已複製。','コピーしました。'],
  manual:['Select and copy the text below.','请手动复制下方内容。','請手動複製下方內容。','下のテキストを選択してコピーしてください。'],
  revoke:['Revoke link','撤销链接','撤銷連結','共有を停止'],
  revokeHint:['The link and all embeds will stop working. This cannot be undone. Your library is unaffected.','原链接和所有嵌入页面都会失效，无法恢复。书房里的书会保留。','原連結與所有嵌入頁面都會失效，無法復原。書房裡的書會保留。','リンクと埋め込みは無効になります。元には戻せません。書斎の本は残ります。'],
  revoked:['Sharing stopped.','分享已撤销。','分享已撤銷。','共有を停止しました。'],
  loading:['Loading shelves…','正在读取书架…','正在讀取書架…','本棚を読み込み中…'],
  saving:['Saving…','正在保存…','正在儲存…','保存中…'],
  retry:['Try again','重试','重試','再試行'],
  reload:['Reload shelves','重新读取书架','重新讀取書架','本棚を再読み込み'],
  conflict:['This shelf changed elsewhere. Reload before editing again.','书架已在别处更改，请重新读取后再编辑。','書架已在別處變更，請重新讀取後再編輯。','別の場所で変更されました。再読み込みしてから編集してください。'],
  error:['Could not complete the request. Check your connection and try again.','操作未完成，请检查网络后重试。','操作未完成，請檢查網路後重試。','操作を完了できませんでした。接続を確認してもう一度お試しください。']
};

const validText=(value,max)=>[...value].length<=max&&!/[\p{Cc}\p{Cs}\p{Zl}\p{Zp}\u202a-\u202e\u2066-\u2069]/u.test(value);
const revisionOf=project=>({id:project.id,revision:project.revision});

// Keep the editor independent of the signed-in library's private annotations,
// reading state, and the search/filter URL. Nothing gets persisted as a draft.
export function mountShelfPublish({trigger,api,getOwner,getBooks,getLocale,bookCoverLabel,bookCoverSearchText,paintBookCover,
  origin=location.origin,writeText=value=>navigator.clipboard.writeText(value)}){
  const doc=trigger.ownerDocument;
  const text=key=>labels[key][Math.max(0,locales.indexOf(getLocale()))];
  const bookCount=n=>({'zh-Hans':n+' 本书','zh-Hant':n+' 本書',ja:n+'冊'})[getLocale()]||(n===1?'1 book':n+' books');
  const node=(tag,cls='',value='')=>{
    const el=doc.createElement(tag);
    if(cls)el.className=cls;
    if(value)el.textContent=value;
    return el;
  };
  const label=(el,key)=>{el.dataset.publishText=key;el.textContent=text(key);return el;};
  const hint=key=>label(node('p','sp-hint'),key);
  const dialog=node('dialog','shelf-publish-dialog'),header=node('header'),heading=node('h2'),body=node('div','sp-body'),footer=node('footer');
  const notice=node('p','sp-notice'),manual=node('textarea','sp-manual');
  let owner=null,sequence=0,busy=false,projects=[],catalog=new Map(),back=null;
  const current=ticket=>dialog.open&&ticket===sequence&&owner===getOwner();
  function action(key,run,cls=''){
    const button=node('button',cls);
    button.type='button';button.dataset.publishAction=key;
    button.addEventListener('click',()=>{if(current(sequence)&&(!busy||key==='close')&&!button.disabled&&dialog.contains(button))run();});
    return label(button,key);
  }
  function icon(key,symbol,run){
    const el=action(key,run,'sp-icon');
    delete el.dataset.publishText;el.textContent=symbol;
    el.setAttribute('aria-label',text(key));el.title=text(key);
    return el;
  }
  function relabel(){
    dialog.lang=getLocale();
    for(const el of dialog.querySelectorAll('[data-publish-text]'))el.textContent=text(el.dataset.publishText);
    for(const el of dialog.querySelectorAll('.sp-icon')){
      el.title=text(el.dataset.publishAction);el.setAttribute('aria-label',el.title);
    }
    for(const el of dialog.querySelectorAll('[data-books]'))el.textContent=bookCount(Number(el.dataset.books));
    for(const el of dialog.querySelectorAll('[data-edition]')){
      const book=catalog.get(el.dataset.edition),identity=bookCoverLabel(book,getLocale());
      el.firstChild.textContent=identity.title;el.lastChild.textContent=identity.author;
    }
  }
  function message(key,error=false){
    manual.hidden=true;manual.value='';
    notice.classList.toggle('sp-error',error);
    if(key)label(notice,key);
    else{notice.textContent='';delete notice.dataset.publishText;}
  }
  function page(key,onBack=close){
    sequence++;back=onBack;message(null);label(heading,key);
    body.replaceChildren();footer.replaceChildren();body.scrollTop=0;
    heading.focus({preventScroll:true});
  }
  function clear(){
    sequence++;owner=null;back=null;projects=[];catalog.clear();busy=false;
    if(dialog.open)dialog.close();
    body.replaceChildren();footer.replaceChildren();message(null);dialog.removeAttribute('aria-busy');
  }
  function close(){clear();trigger.focus({preventScroll:true});}
  function leave(){if(current(sequence))busy?close():back?.();}
  heading.id='shelf-publish-heading';heading.tabIndex=-1;
  dialog.setAttribute('aria-labelledby',heading.id);
  notice.setAttribute('role','status');
  manual.readOnly=true;manual.hidden=true;manual.setAttribute('aria-labelledby','shelf-publish-notice');notice.id='shelf-publish-notice';
  header.append(heading,icon('close','×',leave));
  dialog.append(header,body,notice,manual,footer);doc.body.append(dialog);
  dialog.addEventListener('cancel',event=>{event.preventDefault();leave();});
  dialog.addEventListener('close',()=>{if(!dialog.open&&owner!==null)clear();});
  // Handle the backdrop before the shared dialog listener. An unfinished
  // selection needs the same discard prompt as Escape or the close button.
  const outside=event=>event.target===dialog&&pointOutside(dialog.getBoundingClientRect(),event.clientX,event.clientY);
  let backdrop=false;
  dialog.addEventListener('pointerdown',event=>{backdrop=outside(event);});
  dialog.addEventListener('click',event=>{
    if(!outside(event))return;
    event.stopImmediatePropagation();
    if(backdrop)leave();
    backdrop=false;
  },true);

  async function load(){
    page('manage');message('loading');
    const ticket=sequence;
    try{
      const result=await api(endpoint);
      if(!current(ticket))return;
      projects=result.projects;
      if(projects.length)list();else edit();
    }catch{
      if(!current(ticket))return;
      message('error',true);footer.append(action('retry',load,'outline'));
    }
  }
  function open(){
    if(dialog.open)return;
    owner=getOwner();
    for(const {bookId,title,author,visibility,cover} of getBooks()){
      if(visibility==='public')catalog.set(bookId,{bookId,title,author,visibility,cover});
    }
    dialog.lang=getLocale();dialog.showModal();void load();
  }
  async function copy(value){
    const ticket=++sequence;
    try{
      await writeText(value);
      if(current(ticket))message('copied');
    }catch{
      if(!current(ticket))return;
      message('manual');manual.value=value;manual.hidden=false;manual.focus();manual.select();
    }
  }
  function list(){
    page('manage');
    if(!projects.length)body.append(hint('noProjects'));
    for(const project of projects){
      const links=publicShelfLinks(origin,project.id);
      if(!links)continue;
      const row=node('section','sp-project'),title=node('a','sp-name',project.title);
      title.href=links.url;title.target='_blank';title.rel='noopener noreferrer';title.dir='auto';
      title.id='sp-project-'+project.id;row.setAttribute('aria-labelledby',title.id);
      const summary=node('p','sp-hint'),count=node('span','',bookCount(project.ids.length));
      count.dataset.books=String(project.ids.length);summary.append(count);
      if(project.byline)summary.append(node('span','',project.byline));
      row.append(title,summary);
      const actions=node('div','sp-actions');
      actions.append(action('copy',()=>copy(links.url)),action('embed',()=>copy(links.iframe)),action('edit',()=>edit(project)),action('revoke',()=>revoke(project),'sp-danger'));
      row.append(actions);body.append(row);
    }
    footer.append(action('create',()=>edit(),'primary'));
  }
  function revoke(project){
    page('revoke',list);
    body.append(node('h3','sp-name',project.title),hint('revokeHint'));
    footer.append(action('cancel',list),action('revoke',()=>save({...revisionOf(project),revoke:true}),'outline sp-danger'));
    footer.firstChild.focus();
  }
  async function save(payload){
    const ticket=++sequence;
    busy=true;dialog.setAttribute('aria-busy','true');message('saving');
    try{
      const result=await api(endpoint,payload);
      if(!current(ticket))return;
      if(payload.revoke?!result.revoked:!result.project)throw Error();
      busy=false;dialog.removeAttribute('aria-busy');
      projects=projects.filter(item=>item.id!==payload.id);
      if(!payload.revoke)projects.unshift(result.project);
      list();message(payload.revoke?'revoked':payload.id?'updated':'saved');
    }catch(error){
      if(!current(ticket))return;
      busy=false;dialog.removeAttribute('aria-busy');
      if(error.status===409||error.status===404){
        message('conflict',true);footer.replaceChildren(action('reload',load,'outline'));back=close;
        for(const button of body.querySelectorAll('button'))button.disabled=true;
        footer.firstChild.focus();
      }else message('error',true);
    }
  }

  function identity(book,withCover=false){
    const row=node('span','sp-edition');
    if(withCover){
      const art=node('span','sp-cover');art.setAttribute('aria-hidden','true');
      paintBookCover(art,book);row.append(art);
    }
    const copy=node('span','sp-identity'),info=bookCoverLabel(book,getLocale());
    copy.dataset.edition=book.bookId;
    copy.append(node('strong','',info.title),node('small','',info.author));
    row.append(copy);return row;
  }

  function edit(project=null){
    const draft={title:project?.title||'',byline:project?.byline||'',ids:[...(project?.ids||[])]};
    const original=JSON.stringify(draft),done=projects.length?list:close;
    let query='',scrollTop=0;

    function cancel(){
      if(JSON.stringify(draft)===original)return done();
      scrollTop=body.scrollTop;page('discard',choose);
      body.append(hint('discardHint'));
      footer.append(action('back',choose),action('discard',done,'outline sp-danger'));
      footer.firstChild.focus();
    }
    function choose(){
      page(project?'editing':'create',cancel);
      const fields=node('div','sp-fields'),choices=node('div','sp-choices');
      const next=action('preview',preview,'primary'),count=node('span','sp-count');
      const unavailable=draft.ids.filter(id=>!catalog.has(id));
      count.setAttribute('role','status');
      const inputs={};
      function field(key,max){
        const wrap=node('label'),cap=node('span','sp-caption'),counter=node('span','sp-counter'),input=node('input');
        input.name=key;input.autocomplete='off';input.value=draft[key];input.required=key==='title';input.dir='auto';
        inputs[key]=input;
        cap.append(label(node('span'),key),counter);wrap.append(cap,input);fields.append(wrap);
        const sync=()=>{
          const value=draft[key]=input.value;
          counter.textContent=[...value].length+' / '+max;
          input.setAttribute('aria-invalid',String(!validText(value,max)));
        };
        sync();input.addEventListener('input',()=>{sync();validate();});
      }
      function validate(){
        const invalid=Object.values(inputs).some(el=>el.getAttribute('aria-invalid')==='true');
        next.disabled=invalid||!draft.title.trim()||draft.ids.length<1||draft.ids.length>24||draft.ids.some(id=>!catalog.has(id));
        count.replaceChildren(label(node('span'),'selected'),' '+draft.ids.length+' / 24');
        message(invalid?'invalid':draft.ids.length===24?'limit':null,invalid);
        for(const input of choices.querySelectorAll('input'))input.disabled=!input.checked&&draft.ids.length>=24;
      }
      field('title',64);field('byline',40);
      const search=node('input','sp-search'),find=node('label','sp-find');
      search.type='search';search.autocomplete='off';search.value=query;
      find.append(label(node('span'),'search'),search);
      const empty=hint('empty');
      body.append(fields,hint('select'));
      if(unavailable.length){
        const warning=hint('missing');body.append(warning);
        for(const id of unavailable){
          const row=node('div','sp-choice');
          row.append(label(node('span'),'unavailable'),action('remove',()=>{
            draft.ids.splice(draft.ids.indexOf(id),1);row.remove();
            warning.hidden=draft.ids.every(key=>catalog.has(key));validate();search.focus();
          }));
          body.append(row);
        }
      }
      body.append(find,choices,empty);
      const rows=[];
      for(const book of catalog.values()){
        const id=book.bookId,row=node('label','sp-choice'),input=node('input');
        input.type='checkbox';input.value=id;input.checked=draft.ids.includes(id);
        input.addEventListener('change',()=>{
          const index=draft.ids.indexOf(id);
          if(input.checked&&index<0&&draft.ids.length<24)draft.ids.push(id);
          if(!input.checked&&index>=0)draft.ids.splice(index,1);
          input.checked=draft.ids.includes(id);validate();
        });
        row.append(input,identity(book));choices.append(row);
        const info=bookCoverLabel(book,getLocale());
        rows.push({row,search:[bookCoverSearchText(book),info.title,info.author].join(' ').toLowerCase()});
      }
      function filter(){
        query=search.value;const q=query.trim().toLowerCase();
        for(const item of rows)item.row.hidden=!item.search.includes(q);
        empty.hidden=rows.some(item=>!item.row.hidden);
      }
      search.addEventListener('input',filter);
      footer.append(count,action('cancel',cancel),next);
      filter();validate();body.scrollTop=scrollTop;
    }

    function preview(){
      scrollTop=body.scrollTop;
      page('preview',choose);
      const title=node('h3','sp-name',draft.title.trim());title.dir='auto';body.append(title);
      if(draft.byline.trim())body.append(node('p','sp-hint',draft.byline.trim()));
      body.append(hint('visibility'));
      const order=node('ol','sp-order');body.append(order);
      function numberRows(){
        Array.from(order.children).forEach((row,index)=>{
          row.firstChild.textContent=String(index+1);
          row.querySelector('[data-publish-action=earlier]').disabled=index===0;
          row.querySelector('[data-publish-action=later]').disabled=index===draft.ids.length-1;
        });
      }
      draft.ids.forEach((id,index)=>{
        const row=node('li'),controls=node('div','sp-move'),edition=identity(catalog.get(id),true);
        edition.id='sp-edition-'+index;controls.setAttribute('role','group');controls.setAttribute('aria-labelledby',edition.id);
        function move(step){
          const from=draft.ids.indexOf(id),to=from+step;
          draft.ids.splice(from,1);draft.ids.splice(to,0,id);
          if(step===1)row.nextElementSibling.after(row);
          else row.previousElementSibling.before(row);
          numberRows();
          const preferred=step===1?later:earlier;
          (preferred.disabled?(step===1?earlier:later):preferred).focus();
        }
        const earlier=icon('earlier','↑',()=>move(-1)),later=icon('later','↓',()=>move(1));
        const remove=icon('remove','×',()=>{
          const from=draft.ids.indexOf(id);
          draft.ids.splice(from,1);row.remove();
          if(!draft.ids.length){choose();return;}
          numberRows();order.children[Math.min(from,draft.ids.length-1)].querySelector('[data-publish-action=remove]').focus();
        });
        controls.append(earlier,later,remove);
        row.append(node('span','sp-number'),edition,controls);order.append(row);
      });
      numberRows();
      footer.append(action('back',choose),action(project?'update':'publish',()=>save({
        ...(project?revisionOf(project):{}),title:draft.title.trim(),byline:draft.byline.trim(),ids:[...draft.ids]
      }),'primary'));
    }
    choose();
  }
  return {open,clear,relabel};
}
