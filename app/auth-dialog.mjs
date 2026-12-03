import {createAuthFlow,createAuthRequestGuard} from './auth-flow.mjs';
import {t,onUiLocaleChange,uiReady,bindUi,uiHref,getUiLocale} from './ui-locale.mjs';

const pairingURL='/api/auth/pairing/';
const pairingToken=/^[A-Za-z0-9_-]{42}[AEIMQUYcgkosw048]$/;

export function mountAuthDialog({dialog,api,getSession,onAuthenticated,onSessionSettled=async()=>{},getReturnTo}){
  const $=id=>dialog.querySelector('#'+id);
  const requestGuard=createAuthRequestGuard();let flow=createAuthFlow({requestGuard}),timer=null,provisional=null,disposed=false;
  let pairing=null,pollTimer=null;
  const listeners=[];const listen=(node,event,handler)=>{node.addEventListener(event,handler);listeners.push(()=>node.removeEventListener(event,handler));};
  const unbind=bindUi(dialog);
  function passwordLabels(){for(const button of dialog.querySelectorAll('[data-password-toggle]')){const visible=$(button.dataset.passwordToggle).type==='text';button.textContent=t(visible?'auth.password.hide':'auth.password.show');button.setAttribute('aria-pressed',String(visible));button.setAttribute('aria-label',t('auth.password.'+(visible?'hide':'show')+(button.dataset.passwordToggle==='new-password'?'New':'Login')));}}
  function clearPasswords(){for(const id of ['auth-password','new-password']){$(id).value='';$(id).type='password';}passwordLabels();}
  const pairingAvailable=()=>{const session=getSession();return !session?.user&&session?.pairing?.version===1;};
  const pairingEnded=()=>pairing?.status==='expired'||pairing?.status==='failed';
  const isCurrentPairing=attempt=>!disposed&&dialog.open&&pairing===attempt;

  // Presentation only: no flow mutation, input writes, focus, request or timer
  // restart on a language commit. Deadlines remain owned by the existing flow.
  function updateLabels(){
    if(disposed)return;
    dialog.setAttribute('lang',getUiLocale());
    const v=flow.view(),codeStep=v.step==='code',setup=v.step==='set-password',password=v.method==='password',login=v.purpose==='login';
    $('auth-title').textContent=t(pairing?'auth.pairing.title':'auth.title.'+(setup?'setup':codeStep?'code':v.purpose));
    const intro=$('auth-intro');
    intro.hidden=pairingEnded();
    intro.textContent=intro.hidden?'':t(pairing?'auth.pairing.intro':'auth.intro.'+(setup?'setup':codeStep?'code':!login?v.purpose:password?'password':'email'));
    const pairingStatus=$('auth-pairing-status'),pairingMessage=pairing?t('auth.pairing.'+pairing.status):'';
    if(pairingStatus.textContent!==pairingMessage)pairingStatus.textContent=pairingMessage;
    $('send-code').textContent=t(v.action==='password'?'auth.entering':v.action==='send'?'auth.sending':password?(v.passwordCooldownSeconds?'auth.password.wait':'auth.enter'):(v.cooldownSeconds?'auth.code.wait':'auth.code.send'),{seconds:password?v.passwordCooldownSeconds:v.cooldownSeconds});
    $('verify-code').textContent=t(v.action==='verify'?'auth.verifying':login?'auth.enter':'auth.email.verify');
    $('save-password').textContent=t(v.action==='save-password'?'auth.password.saving':'auth.password.save');
    $('resend-code').textContent=t(v.action==='send'?'auth.sending':v.cooldownSeconds?'auth.code.resendWait':'auth.code.resend',{seconds:v.cooldownSeconds});
    $('auth-expiry').textContent=v.expired?t('auth.code.expired'):v.delivered?t('auth.code.valid'):'';
    $('auth-availability').textContent=t('auth.availability');
    $('auth-status').textContent=v.error?t(v.error.id):v.action==='send'?t('auth.code.sending'):codeStep&&v.expired?t('auth.code.expiredHelp'):'';
    const sample=dialog.querySelector('.auth-skip');if(sample)sample.href=uiHref('/read?book=gutenberg-alice');
    passwordLabels();
  }
  function render(){
    if(disposed)return;
    const v=flow.view(),session=getSession()||{},codeStep=v.step==='code',setup=v.step==='set-password',password=v.method==='password',login=v.purpose==='login';
    const pairingStep=!!pairing,hasPairing=pairingAvailable(),hasCode=pairing?.status==='pending'||pairing?.status==='reconnecting';
    $('auth-email-step').hidden=pairingStep||codeStep||setup;$('auth-code-step').hidden=pairingStep||!codeStep;$('auth-setup-step').hidden=pairingStep||!setup;
    $('auth-pairing-step').hidden=!pairingStep;
    $('auth-pairing-code').hidden=!hasCode;
    $('auth-pairing-refresh').hidden=!pairingEnded();
    $('auth-pairing-refresh').disabled=!!requestGuard.current();
    $('auth-footer').hidden=pairingStep;
    $('auth-password-field').hidden=!password;$('auth-password').required=password&&!codeStep&&!setup&&!pairingStep;
    $('auth-alternatives').hidden=pairingStep||codeStep||setup||!login;
    $('login-pairing').hidden=!hasPairing;$('login-pairing').disabled=v.busy;
    $('auth-entry-actions').hidden=pairingStep||setup;
    $('use-code').hidden=!password||!login||codeStep;
    $('use-password').hidden=password&&!codeStep&&login;
    $('forgot-password').hidden=!password||!login||codeStep;
    $('auth-signup').hidden=codeStep||setup||!login||!session.passwordAvailable;
    $('auth-recipient').textContent=v.email;
    if($('email').value.trim().toLowerCase()!==v.email)$('email').value=v.email;
    if($('email-code').value!==v.code)$('email-code').value=v.code;
    for(const id of ['email','email-code','auth-password','new-password'])$(id).disabled=v.busy;
    $('change-email').disabled=!!requestGuard.current();
    $('send-code').disabled=v.busy||!$('email').validity.valid||password&&!$('auth-password').value||(password?!session.passwordAvailable||v.passwordCooldownSeconds>0:!session.emailAvailable||v.cooldownSeconds>0);
    $('verify-code').disabled=v.busy||v.code.length!==v.digits||v.expired;
    $('save-password').disabled=v.busy;
    $('resend-code').disabled=v.busy||!session.emailAvailable||v.cooldownSeconds>0;
    for(const id of ['use-code','forgot-password','create-account'])$(id).disabled=v.busy||!session.emailAvailable;
    $('create-account').disabled||=!session.passwordAvailable;
    $('use-password').disabled=!!requestGuard.current();
    for(const button of dialog.querySelectorAll('[data-password-toggle]'))button.disabled=v.busy;
    for(const provider of ['google','apple']){
      const button=$('login-'+provider),enabled=!!session.providers?.[provider];button.disabled=!enabled||v.busy;
      button.querySelector('.provider-state').hidden=enabled;
    }
    $('auth-availability').hidden=!!(pairingStep||hasPairing||session.emailAvailable||session.passwordAvailable||session.localAvailable||session.providers?.google||session.providers?.apple);
    $('local-entry').hidden=pairingStep||!session.localAvailable;$('local-login').disabled=v.busy;
    dialog.setAttribute('aria-busy',String(!pairingStep&&v.busy));dialog.dataset.step=pairingStep?'pairing':v.step;
    $('auth-status').hidden=pairingStep;$('auth-status').classList.toggle('error',!!v.error);$('auth-status').setAttribute('role',v.error?'alert':'status');
    $('email').setAttribute('aria-invalid',String(!!v.error&&!codeStep&&!setup&&!password));
    $('email-code').setAttribute('aria-invalid',String(!!v.error&&codeStep));
    $('auth-password').setAttribute('aria-invalid',String(!!v.error&&password));
    updateLabels();
  }
  async function cancelPairing(credentials){
    try{await api(pairingURL+'cancel',credentials,{keepalive:true});}catch{} // The server also expires abandoned requests.
  }
  function stopPairing(next=null,{cancel=true}={}){
    const previous=pairing;
    pairing=next;
    clearTimeout(pollTimer);
    pollTimer=null;
    if(!previous)return;
    $('auth-pairing-qr').textContent='';
    $('auth-pairing-confirmation').textContent='';
    if(cancel&&previous.credentials)void cancelPairing(previous.credentials);
  }
  function showPairingEnd(attempt,status){
    if(!isCurrentPairing(attempt))return;
    stopPairing({status},{cancel:status!=='expired'||Date.now()>=attempt.expiresAt});
    render();
  }
  function schedulePairingPoll(attempt,delay=attempt.pollDelay){
    if(!isCurrentPairing(attempt))return;
    pollTimer=setTimeout(()=>void pollPairing(attempt),Math.max(0,Math.min(delay,attempt.expiresAt-Date.now())));
  }
  async function reconcilePairingSession(){
    try{await onSessionSettled();}catch{}
  }
  async function pollPairing(attempt){
    if(!isCurrentPairing(attempt))return;
    if(Date.now()>=attempt.expiresAt){showPairingEnd(attempt,'expired');return;}
    // A poll can write the session cookie. Hold the same guard as password and
    // social sign-in until the receipt (or an ambiguous response) is reconciled.
    const ticket={action:'pairing'};
    if(!requestGuard.reserve(ticket)){schedulePairingPoll(attempt);return;}
    try{
      const result=await api(pairingURL+'poll',attempt.credentials);
      if(result.status==='pending'){
        if(isCurrentPairing(attempt)){attempt.status='pending';schedulePairingPoll(attempt);}
        return;
      }
      if(result.status!=='complete'||!result.user?.id)throw Error('Invalid sign-in receipt');
      if(!isCurrentPairing(attempt)){await reconcilePairingSession();return;}
      stopPairing(null,{cancel:false});
      dialog.close();
      await onAuthenticated();
    }catch(error){
      if(error?.status===429){
        schedulePairingPoll(attempt,Math.max(attempt.pollDelay,(Number(error.retryAfter)||5)*1000));
      }else if(!error?.status||error.status===408||error.status>=500){
        await reconcilePairingSession();
        if(isCurrentPairing(attempt)){
          attempt.status='reconnecting';
          schedulePairingPoll(attempt,Math.max(attempt.pollDelay,5000));
        }
      }else{
        showPairingEnd(attempt,error.status===410?'expired':'failed');
        if(error.status===409)await reconcilePairingSession();
      }
    }finally{
      requestGuard.release(ticket);
      render();
    }
  }
  async function startPairing(){
    if(disposed||!dialog.open||!pairingAvailable()||flow.view().busy||(pairing&&!pairingEnded()))return;
    clearPasswords();
    const attempt={status:'creating'};
    stopPairing(attempt);
    render();
    $('auth-title').focus();
    try{
      const {default:qrcode}=await import('./vendor/share-qr.mjs');
      if(!isCurrentPairing(attempt))return;
      const startedAt=Date.now();
      const {id,verifier,confirmationCode,expiresIn,pollInterval}=await api(pairingURL+'start',{target:'web'});
      if(typeof id!=='string'||typeof verifier!=='string'||!pairingToken.test(id)||!pairingToken.test(verifier))throw Error('Invalid sign-in request');
      const credentials={id,verifier};
      if(!isCurrentPairing(attempt)){void cancelPairing(credentials);return;}
      attempt.credentials=credentials;
      if(typeof confirmationCode!=='string'||!/^\d{6}$/.test(confirmationCode)||!Number.isInteger(expiresIn)||expiresIn<=0||!Number.isInteger(pollInterval)||pollInterval<=0)throw Error('Invalid sign-in request');
      attempt.expiresAt=startedAt+expiresIn*1000;
      attempt.pollDelay=pollInterval*1000;
      if(Date.now()>=attempt.expiresAt){showPairingEnd(attempt,'expired');return;}
      const qr=qrcode(0,'M');
      qr.addData('leafhour://pair/'+id);
      qr.make();
      $('auth-pairing-qr').innerHTML=qr.createSvgTag({cellSize:1,margin:4,scalable:true});
      $('auth-pairing-confirmation').textContent=confirmationCode;
      attempt.status='pending';
      render();
      schedulePairingPoll(attempt);
    }catch(error){
      showPairingEnd(attempt,error?.status===410?'expired':'failed');
    }
  }
  function closeDialog(){
    stopPairing();
    if(dialog.open)dialog.close();else{clearPasswords();flow.close();}
  }
  function choose(method,purpose='login'){
    if(disposed||pairing)return;
    flow.setEmail($('email').value);if(!flow.choose(method,purpose))return;clearPasswords();render();$('email').focus();
  }
  async function send(){
    if(disposed||pairing)return;
    const operation=flow;operation.setEmail($('email').value);const ticket=operation.begin('send');if(!ticket)return;render();
    try{const result=await api('/api/auth/code',{email:ticket.email,purpose:ticket.purpose});if(flow===operation&&operation.sent(ticket,result)){render();$('email-code').focus();}}
    catch(error){if(flow===operation&&operation.failed(ticket,error)){render();if(dialog.open)$(operation.view().step==='code'?'email-code':'email').focus();}}
  }
  async function finish(ticket,url,body){
    const operation=flow;render();
    try{
      const result=await api(url,body);
      if(flow!==operation||!operation.verified(ticket,result)){await onSessionSettled();return;}
      clearPasswords();
      if(operation.view().step==='set-password'){provisional={userId:result.user.id,setupToken:result.passwordSetupToken};render();await onSessionSettled();if(flow===operation&&dialog.open)$('new-password').focus();return;}
      provisional=null;dialog.close();await onAuthenticated();
    }catch(error){if(flow===operation&&operation.failed(ticket,error)){render();if(dialog.open)(ticket.action==='password'?$('auth-password'):ticket.action==='save-password'?$('new-password'):$('email-code')).focus();}else await onSessionSettled();}
    finally{operation.settled(ticket);render();if(flow===operation&&dialog.open){const v=operation.view();if(v.step==='set-password')$('new-password').focus();else if(v.error)(ticket.action==='password'?$('auth-password'):$('email-code')).focus();}}
  }
  listen($('email-form'),'submit',e=>{
    e.preventDefault();if(pairing)return;flow.setEmail($('email').value);
    if(flow.view().method==='code'){send();return;}
    const ticket=flow.begin('password');if(ticket)finish(ticket,'/api/auth/password',{email:ticket.email,password:$('auth-password').value});
  });
  listen($('email'),'input',()=>{flow.setEmail($('email').value);render();});
  listen($('auth-password'),'input',render);
  listen($('email-code'),'input',()=>{flow.setCode($('email-code').value);render();});
  listen($('verify-form'),'submit',e=>{e.preventDefault();const ticket=flow.begin('verify');if(ticket)finish(ticket,'/api/auth/verify',{email:ticket.email,code:ticket.code,purpose:ticket.purpose});});
  listen($('password-setup-form'),'submit',e=>{e.preventDefault();const ticket=flow.begin('save-password');if(ticket)finish(ticket,'/api/auth/password/setup',{password:$('new-password').value,setupToken:provisional?.setupToken});});
  listen($('resend-code'),'click',send);
  listen($('change-email'),'click',()=>{if(flow.changeEmail()){clearPasswords();render();$('email').focus();}});
  listen($('use-code'),'click',()=>choose('code'));
  listen($('use-password'),'click',()=>choose('password'));
  listen($('forgot-password'),'click',()=>choose('code','recovery'));
  listen($('create-account'),'click',()=>choose('code','signup'));
  for(const button of dialog.querySelectorAll('[data-password-toggle]'))listen(button,'click',()=>{const input=$(button.dataset.passwordToggle);input.type=input.type==='password'?'text':'password';passwordLabels();});
  listen($('local-login'),'click',()=>{if(pairing)return;const ticket=flow.begin('local');if(ticket)finish(ticket,'/api/auth/local',{});});
  for(const provider of ['google','apple'])listen($('login-'+provider),'click',async()=>{
    if(pairing||!getSession()?.providers?.[provider])return;const operation=flow,ticket=operation.begin('oauth');if(!ticket)return;render();
    try{const {url}=await api('/api/auth/oauth',{provider,next:getReturnTo()});if(flow===operation&&operation.isCurrent(ticket))location.assign(url);}
    catch(error){if(flow===operation&&operation.failed(ticket,error))render();}
    finally{operation.settled(ticket);render();}
  });
  listen($('login-pairing'),'click',startPairing);
  listen($('auth-pairing-refresh'),'click',startPairing);
  listen($('auth-pairing-back'),'click',()=>{
    stopPairing();
    render();
    $(requestGuard.current()||!pairingAvailable()?'auth-title':'login-pairing').focus();
  });
  listen(dialog,'cancel',event=>{if(pairing){event.preventDefault();closeDialog();}});
  listen(dialog,'close',()=>{if(dialog.open)return;const reconcile=provisional;provisional=null;stopPairing();clearPasswords();flow.close();clearInterval(timer);timer=null;render();if(reconcile)onSessionSettled();});
  const view=dialog.ownerDocument?.defaultView;
  if(view)listen(view,'pagehide',()=>{if(pairing){stopPairing();render();}});
  const offLocale=onUiLocaleChange(updateLabels);void uiReady.then(updateLabels);updateLabels();
  return {
    open(message){if(disposed)return;stopPairing();flow.open();if(!getSession()?.passwordAvailable&&getSession()?.emailAvailable)flow.choose('code');if(message)flow.notice(message);render();if(!dialog.open)dialog.showModal();clearInterval(timer);timer=setInterval(()=>{
      if(pairing?.expiresAt<=Date.now())showPairingEnd(pairing,'expired');else render();
    },1000);$('email').focus();},
    close:closeDialog,
    reset(){provisional=null;stopPairing();clearPasswords();flow.close();flow=createAuthFlow({requestGuard});if(dialog.open)dialog.close();render();},
    isSettingPasswordFor:userId=>!!userId&&provisional?.userId===userId&&flow.view().step==='set-password',
    hasPendingSessionChange:()=>!!requestGuard.current(),
    updateCapabilities:render,updateLabels,
    dispose(){if(disposed)return;stopPairing();disposed=true;offLocale();unbind();clearInterval(timer);timer=null;for(const off of listeners)off();clearPasswords();flow.close();if(dialog.open)dialog.close();provisional=null;}
  };
}
