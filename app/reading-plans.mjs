import {getUiLocale,onUiLocaleChange,t,uiHref} from './ui-locale.mjs';

const base='/api/library/reading-plans';
const states=['unread','reading','finished'];
const id=value=>typeof value==='string'&&/^[A-Za-z0-9_-]{1,128}$/.test(value)?value:null;
const operation=()=>crypto.randomUUID();
const planUrl=value=>uiHref('/library?workspace=plans'+(value?'&plan='+encodeURIComponent(value):''));
const formatDate=value=>value?new Intl.DateTimeFormat(getUiLocale(),{month:'short',day:'numeric',timeZone:'UTC'}).format(new Date(value+'T00:00:00Z')):'';
const minutes=value=>t('plans.minutes',{count:value});
const localLink=value=>typeof value==='string'&&/^\/(?:read\?|library\?workspace=notes&)/.test(value)&&!/[\s\\]/.test(value)?uiHref(value):null;

export function mountReadingPlans({root,api,getSession,getOwner,openAuth,window=globalThis.window,document=globalThis.document}){
  let owner,epoch=0,controller,plans=[],plan=null,selection=id(new URLSearchParams(window.location.search).get('plan'));
  let statusFilter='all',showArchived=false,loading=true,error='',mutating=false,editorFocus,editorEpoch,activeRequest;
  const make=(tag,cls,value)=>{const node=document.createElement(tag);if(cls)node.className=cls;if(value!==undefined)node.textContent=value;return node;};
  const button=(label,action,cls='rp-button')=>{
    const node=make('button',cls,label);node.type='button';node.addEventListener('click',action);return node;
  };
  const msg=key=>t('plans.'+key);
  const rail=make('aside','rp-rail'),detail=make('section','rp-detail'),message=make('p','rp-notice');
  message.setAttribute('role','status');
  const shell=make('div','rp-layout');shell.append(rail,detail);
  const dialog=make('dialog','rp-dialog'),form=make('form','rp-form'),dialogTitle=make('h2');
  dialogTitle.id='reading-plans-editor-title';dialog.setAttribute('aria-labelledby',dialogTitle.id);
  const fields=make('div','rp-fields'),dialogError=make('p','rp-notice');
  dialogError.setAttribute('role','alert');
  const footer=make('div','rp-dialog-actions'),cancel=button(msg('cancel'),()=>dialog.close());
  const submit=make('button','rp-button rp-primary',msg('save'));submit.type='submit';
  footer.append(cancel,submit);form.append(dialogTitle,fields,dialogError,footer);dialog.append(form);
  dialog.addEventListener('close',()=>{activeRequest=null;if(editorFocus?.isConnected)editorFocus.focus();});
  root.classList.add('reading-plans');root.replaceChildren(message,shell,dialog);
  const current=at=>at===epoch&&owner===getOwner();
  const updateURL=value=>window.history.replaceState(window.history.state,'',planUrl(value));

  function showMessage(value=''){error=value;message.textContent=value;}
  function selectedPlanCard(saved){
    const counts=Object.fromEntries(states.map(status=>[status,saved.items.filter(item=>item.status===status).length]));
    return {id:saved.id,title:saved.title,date:saved.date,targetMinutes:saved.targetMinutes,archived:saved.archived,
      counts,estimatedMinutes:saved.items.reduce((sum,item)=>sum+item.minutes,0)};
  }
  function apply(saved){plan=saved;selection=saved.id;updateURL(selection);const card=selectedPlanCard(saved);
    plans=plans.some(row=>row.id===card.id)?plans.map(row=>row.id===card.id?card:row):[card,...plans];}

  async function load(){
    if(owner!==getOwner())return;
    const at=++epoch;controller?.abort();controller=new AbortController();const {signal}=controller;
    loading=true;showMessage();paint();
    if(!getSession()?.user){loading=false;paint();return;}
    try{
      const list=await api(base+'?panel=1'+(selection?'&plan='+encodeURIComponent(selection):''),undefined,{signal});if(!current(at))return;
      plans=list.plans;
      selection=plans.some(row=>row.id===selection)?selection:plans.find(row=>!row.archived)?.id??null;
      if(selection&&plans.find(row=>row.id===selection)?.archived)showArchived=true;
      plan=list.selected||null;
      if(!current(at))return;
      updateURL(selection);
    }catch(error){if(current(at))showMessage(error.status===404?msg('missing'):msg('loadFailed'));}
    finally{if(current(at)){loading=false;paint();}}
  }

  async function selectPlan(value){
    const at=++epoch;controller?.abort();controller=new AbortController();
    selection=value;plan=null;statusFilter='all';loading=true;updateURL(value);showMessage();paint();
    try{const result=await api(base+'/'+value,undefined,{signal:controller.signal});if(current(at))plan=result;}
    catch{if(current(at))showMessage(msg('loadFailed'));}
    finally{if(current(at)){loading=false;paint();detail.querySelector('h2')?.focus();}}
  }

  async function mutate(action,{close=false,successMessage=''}={}){
    if(mutating||!getSession()?.user)return;
    const at=epoch;mutating=true;dialogError.textContent='';submit.disabled=true;cancel.disabled=true;paint();
    try{
      const saved=await action();
      if(!current(at))return;
      apply(saved);if(close&&dialog.open)dialog.close();showMessage(successMessage||msg('saved'));
    }catch(error){
      if(!current(at))return;
      const value=error.status===409?msg('conflict'):msg('saveFailed');
      if(close)dialogError.textContent=value;else showMessage(value);
      if(error.status===409&&plan){
        const refreshed=await api(base+'/'+plan.id).catch(()=>null);
        if(current(at)&&refreshed)apply(refreshed);
      }
    }finally{if(current(at)){mutating=false;submit.disabled=false;cancel.disabled=false;paint();}}
  }
  const change=(action,params={})=>api(base+'/'+plan.id,{action,operationId:operation(),baseRevision:plan.revision,...params});

  function editor(title,controls,save,{label=msg('save')}={}){
    editorFocus=document.activeElement;editorEpoch=epoch;dialogTitle.textContent=title;fields.replaceChildren(...controls);
    submit.textContent=label;dialogError.textContent='';activeRequest=save;
    if(!dialog.open)dialog.showModal();fields.querySelector('input,textarea')?.focus();
  }
  const field=(name,{type='text',value='',required=false,max=160}={})=>{
    const label=make('label','rp-field'),input=make(type==='textarea'?'textarea':'input');
    if(type!=='textarea')input.type=type;
    if(type==='number'){input.min='1';input.max='1440';input.step='1';input.inputMode='numeric';}
    else if(type!=='date')input.maxLength=max;
    input.value=value;input.required=required;label.append(make('span','',msg(name)),input);
    return {label,input};
  };
  function editPlan(existing){
    const title=field('name',{value:existing?.title,required:true}),date=field('date',{type:'date',value:existing?.date||''}),
      duration=field('target',{type:'number',value:existing?.targetMinutes??30,required:true}),
      summary=field('summary',{type:'textarea',value:existing?.summary,max:4000});
    const planId=operation();
    editor(existing?msg('editPlan'):msg('newPlan'),[title.label,date.label,duration.label,summary.label],()=>{
      const data={title:title.input.value.trim(),date:date.input.value||null,targetMinutes:Number(duration.input.value),summary:summary.input.value.trim()};
      return existing?change('edit',data):api(base,{id:planId,...data,items:[]});
    });
  }
  function editItem(existing){
    const title=field('itemName',{value:existing?.title,required:true}),duration=field('itemTime',{type:'number',value:existing?.minutes??10,required:true}),
      detail=field('itemDetail',{type:'textarea',value:existing?.detail,max:1000});
    const itemId=existing?.id??operation();
    editor(existing?msg('editItem'):msg('addItem'),[title.label,duration.label,detail.label],()=>change(existing?'editItem':'add',{
      item:{id:itemId,title:title.input.value.trim(),minutes:Number(duration.input.value),detail:detail.input.value.trim(),
        ...(existing?{sourceIndexes:existing.sourceIndexes}:{})}
    }));
  }
  form.addEventListener('submit',event=>{
    event.preventDefault();if(editorEpoch===epoch&&activeRequest&&!mutating)void mutate(activeRequest,{close:true});
  });
  dialog.addEventListener('cancel',event=>{if(mutating)event.preventDefault();});

  function updateStatus(item,status,beforeId){
    if(mutating)return;
    void mutate(()=>change('move',{itemId:item.id,status,...(beforeId?{beforeId}:{})}));
  }
  function card(item,index,group){
    const row=make('article','rp-item');
    row.dataset.itemId=item.id;
    const header=make('div','rp-item-headed'),content=make('div','rp-item-copy');
    content.append(make('h4','',item.title));
    if(item.detail)content.append(make('p','rp-item-detail',item.detail));
    header.append(content,make('span','rp-duration',minutes(item.minutes)));row.append(header);
    const sources=make('ul','rp-item-links');
    for(const sourceIndex of item.sourceIndexes){
      const source=plan.references[sourceIndex],href=localLink(source?.url);if(!href)continue;
      const link=make('a','rp-link',msg(source.kind)+' · '+source.title);
      link.href=href;
      const li=make('li');li.append(link);sources.append(li);
    }
    if(sources.children.length)row.append(sources);
    if(plan.archived)return row;
    const actions=make('div','rp-item-actions'),status=make('select','rp-select');
    status.setAttribute('aria-label',msg('itemStatus')+' '+item.title);
    for(const state of states){const option=make('option','',msg(state));option.value=state;status.append(option);}
    status.value=item.status;status.disabled=mutating;
    status.addEventListener('change',()=>updateStatus(item,status.value));
    const edit=button(msg('editItem'),()=>editItem(item),'rp-button rp-quiet');
    const earlier=button(msg('earlier'),()=>updateStatus(item,item.status,group[index-1]?.id),'rp-button rp-quiet');
    earlier.disabled=mutating||index===0;
    const remove=button(msg('remove'),()=>editor(msg('remove'),[make('p','rp-confirm',item.title)],
      ()=>change('remove',{itemId:item.id}),{label:msg('remove')}),'rp-button rp-quiet');
    for(const control of [edit,remove])control.disabled=mutating;
    actions.append(status,edit,earlier,remove);row.append(actions);return row;
  }

  function paint(){
    const focused=document.activeElement;
    const itemFocus=focused?.closest?.('[data-item-id]')?.dataset.itemId;
    const wasSelect=focused?.tagName==='SELECT';
    cancel.textContent=msg('cancel');
    const head=make('div','rp-rail-head'),back=make('a','rp-back',msg('library'));
    back.href=uiHref('/library');head.append(back,make('h1','',msg('title')));
    document.title=msg('title')+' · Leafhour';
    if(getSession()?.user){
      const create=button(msg('newPlan'),()=>editPlan(null),'rp-button rp-primary');create.disabled=mutating||loading;head.append(create);
    }
    rail.replaceChildren(head);detail.replaceChildren();
    if(!getSession()?.user&&!loading){
      detail.append(make('h2','',msg('signInTitle')),make('p','rp-muted',msg('signInDetail')),button(msg('signIn'),()=>openAuth(),'rp-button rp-primary'));return;
    }
    const list=make('nav','rp-plan-list');list.setAttribute('aria-label',msg('title'));
    for(const saved of plans.filter(row=>showArchived||!row.archived)){
      const item=button(saved.title,()=>void selectPlan(saved.id),'rp-plan-link');
      item.disabled=mutating;
      if(saved.id===selection)item.setAttribute('aria-current','page');
      item.append(make('span','rp-plan-meta',[formatDate(saved.date),minutes(saved.targetMinutes),saved.archived?msg('archived'):null].filter(Boolean).join(' · ')));list.append(item);
    }
    rail.append(list);
    if(plans.some(row=>row.archived)){
      const archive=button(msg(showArchived?'hideArchived':'showArchived'),()=>{showArchived=!showArchived;paint();},'rp-button rp-quiet');
      archive.setAttribute('aria-pressed',String(showArchived));rail.append(archive);
    }
    if(loading){detail.setAttribute('aria-busy','true');detail.append(make('p','rp-muted',msg('loading')));return;}
    detail.setAttribute('aria-busy',String(mutating));
    if(!plan){
      if(error)detail.append(button(msg('retry'),()=>void load()));else detail.append(make('h2','',msg('emptyTitle')),make('p','rp-muted',msg('emptyDetail')));
      return;
    }
    const title=make('h2','',plan.title);title.tabIndex=-1;
    const header=make('header','rp-detail-header'),copy=make('div');
    const total=plan.items.reduce((sum,item)=>sum+item.minutes,0),count=plan.items.filter(item=>item.status==='finished').length;
    copy.append(make('p','rp-plan-meta',[formatDate(plan.date),msg('target')+' '+minutes(plan.targetMinutes)].filter(Boolean).join(' · ')),title);
    if(plan.summary){
      const summary=make('p','rp-summary',plan.summary);
      if(plan.summary.length<=180)copy.append(summary);
      else{
        const details=make('details','rp-description');
        details.append(make('summary','',msg('summary')),summary);copy.append(details);
      }
    }
    const headerActions=make('div','rp-header-actions');
    const archivedAction=button(msg(plan.archived?'restore':'archive'),()=>{
      if(plan.archived)void mutate(()=>change('restore'));
      else editor(msg('archive'),[make('p','',plan.title)],()=>change('stash'),{label:msg('archive')});
    });archivedAction.disabled=mutating;headerActions.append(archivedAction);
    if(!plan.archived){const edit=button(msg('editPlan'),()=>editPlan(plan));edit.disabled=mutating;headerActions.prepend(edit);}
    header.append(copy,headerActions);detail.append(header);
    const meter=make('div','rp-progress'),countLabel=make('span','',t('plans.completed',{count,total:plan.items.length}));
    const progress=make('progress');progress.max=Math.max(plan.items.length,1);progress.value=count;progress.setAttribute('aria-label',countLabel.textContent);
    meter.append(progress,countLabel,make('span','rp-plan-meta',msg('scheduled')+' '+minutes(total)));
    detail.append(meter);
    const tools=make('div','rp-tools'),filters=make('div','rp-filters');
    filters.setAttribute('role','group');filters.setAttribute('aria-label',msg('statusFilters'));
    for(const state of ['all',...states]){
      const n=state==='all'?plan.items.length:plan.items.filter(item=>item.status===state).length;
      const filter=button(msg(state)+' '+n,()=>{statusFilter=state;paint();filtersFocus(state);},'rp-filter');
      filter.dataset.status=state;filter.setAttribute('aria-pressed',String(statusFilter===state));filters.append(filter);
    }
    tools.append(filters);
    if(!plan.archived){const add=button(msg('addItem'),()=>editItem(null),'rp-button rp-primary');add.disabled=mutating;tools.append(add);}
    detail.append(tools);
    for(const state of states){
      if(statusFilter!=='all'&&statusFilter!==state)continue;
      const group=plan.items.filter(item=>item.status===state);
      const section=make('section','rp-group'),heading=make('h3','',msg(state));
      section.setAttribute('aria-label',msg(state));section.append(heading);
      if(!group.length)section.append(make('p','rp-muted',msg('emptyGroup')));
      else section.append(...group.map((item,index)=>card(item,index,group)));
      detail.append(section);
    }
    if(plan.references.length){
      const refs=make('details','rp-references');
      refs.append(make('summary','',msg('sources')));
      for(const source of plan.references){
        const entry=make('figure','rp-reference'),quote=make('blockquote','',source.quote),label=make('figcaption','',msg(source.kind)+' · '),href=localLink(source.url);
        const link=make(href?'a':'span','rp-link',source.title+(source.chapterTitle?' · '+source.chapterTitle:''));
        if(href)link.href=href;label.append(link);entry.append(label,quote);refs.append(entry);
      }
      detail.append(refs);
    }
    if(wasSelect&&itemFocus&&!mutating){
      const target=[...detail.querySelectorAll('[data-item-id]')].find(row=>row.dataset.itemId===itemFocus);
      target?.querySelector('select')?.focus();
    }
  }
  function filtersFocus(value){[...detail.querySelectorAll('[data-status]')].find(node=>node.dataset.status===value)?.focus();}
  function clear(){
    const next=getOwner();
    if(owner&&!owner.startsWith('guest:')&&owner!==next){selection=null;updateURL(null);}
    epoch++;controller?.abort();
    owner=next;plans=[];plan=null;statusFilter='all';showArchived=false;loading=false;mutating=false;
    submit.disabled=false;cancel.disabled=false;
    if(dialog.open)dialog.close();
    showMessage();paint();
  }
  const update=()=>{if(owner!==getOwner())clear();return load();};
  function onPopState(){const target=id(new URLSearchParams(window.location.search).get('plan'));if(target&&target!==selection)void selectPlan(target);}
  window.addEventListener('popstate',onPopState);
  const stopLocale=onUiLocaleChange(paint);
  return {update,clear,failEntry(){loading=false;showMessage(msg('loadFailed'));paint();},returnTo:()=>planUrl(selection),
    dispose(){epoch++;controller?.abort();stopLocale?.();window.removeEventListener('popstate',onPopState);}};
}
