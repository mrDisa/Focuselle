(() => {
 'use strict';
 const workspace=document.querySelector('.workspace');
 const nav=workspace.querySelector('.screen-tabs');
 const tabs=[...nav.querySelectorAll('a[data-view]')];
 const panels=[...workspace.querySelectorAll('[data-view-panel]')];
 const motionQuery='(prefers-reduced-motion: reduce)';
 // Some WebKit releases update the effective preference before updating a
 // retained MediaQueryList. Query the current state at every motion intent.
 const preference=matchMedia(motionQuery);
 const reduced=()=>matchMedia(motionQuery).matches;
 const activeEffects=new Set();
 const byElement=new WeakMap();
 const easing='cubic-bezier(.2,.72,.28,1)';
 let current=-1, swap=0;
 function move(element,frames,options){
   if(reduced()){cancelEffects();return}
   if(!element||!element.animate)return;
   byElement.get(element)?.cancel();
   const effect=element.animate(frames,{...options,easing});
   byElement.set(element,effect);
   activeEffects.add(effect);
   const clear=()=>{activeEffects.delete(effect);if(byElement.get(element)===effect)byElement.delete(element)};
   effect.finished.then(clear,clear);
 }
 function cancelEffects(){
   for(const effect of activeEffects)effect.cancel();
 }
 function followPreference(event){
   if(event?.matches||reduced())cancelEffects();
 }
 if(preference.addEventListener)preference.addEventListener('change',followPreference);
 else if(preference.addListener)preference.addListener(followPreference);
 function animatePanel(panel,token){
   const image=panel.querySelector('.screen-image img');
   if(reduced()){cancelEffects();return}
   if(!image)return;
   const enter=()=>{
     if(reduced()){cancelEffects();return}
     if(token!==swap||panel.hidden||!image.naturalWidth)return;
     // Switch the panel immediately, then animate only its verified-pixels frame.
     move(image,[{opacity:.73},{opacity:1}],{duration:145});
   };
   if(image.complete&&image.naturalWidth)enter();
   else if(typeof image.decode==='function')image.decode().then(enter,()=>{});
   else image.addEventListener('load',enter,{once:true});
 }
 function intro(){
   if(reduced()||location.hash||scrollY>100)return;
   for(const [i,target] of [...document.querySelectorAll('.hero .intro-label,.hero h1,.hero>p:not(.intro-label,.requirements),.hero-actions')].entries()){
     move(target,[{opacity:.87,translate:'0 6px'},{opacity:1,translate:'0 0'}],{duration:240,delay:i*33});
   }
 }
 function watchSections(){
   if(!('IntersectionObserver' in window))return;
   const observer=new IntersectionObserver(entries=>{
     for(const entry of entries){
       if(!entry.isIntersecting)continue;
       observer.unobserve(entry.target);
       move(entry.target,[{opacity:.81,translate:'0 8px'},{opacity:1,translate:'0 0'}],{duration:225});
     }
   },{threshold:.12});
   document.querySelectorAll('.overview,.timer-section,.mobile-entry,.faq,.download').forEach(section=>observer.observe(section));
 }
 function indexByHash(){return panels.findIndex(panel=>'#'+panel.id===location.hash)}
 function select(index, focus=false, store=false, motion=false){
   const changed=current!==index;
   if(changed&&current>=0)byElement.get(panels[current].querySelector('.screen-image img'))?.cancel();
   if(changed){swap++;current=index}
   for(const [i,tab] of tabs.entries()){
     tab.setAttribute('aria-selected',String(index===i));
     tab.tabIndex=index===i?0:-1;
   }
   for(const [i,panel] of panels.entries())panel.hidden=index!==i;
   if(focus)tabs[index].focus({preventScroll:true});
   if(changed&&motion)animatePanel(panels[index],swap);
   if(store){
     const hash='#'+panels[index].id;
     if(location.hash!==hash)history.replaceState(history.state,'',hash);
   }
 }
 workspace.setAttribute('data-tabbed','');
 nav.setAttribute('role','tablist');
 for(const [i,tab] of tabs.entries()){
   tab.setAttribute('role','tab');
   tab.setAttribute('aria-controls',panels[i].id);
   panels[i].setAttribute('role','tabpanel');
   panels[i].setAttribute('aria-labelledby',tab.id);
   panels[i].tabIndex=0;
 }
 const initial=indexByHash();
 select(initial>=0?initial:0);
 nav.addEventListener('click',event=>{
   const tab=event.target.closest('a[data-view]');
   if(!tab||!nav.contains(tab)||event.ctrlKey||event.metaKey||event.shiftKey||event.altKey)return;
   event.preventDefault();
   select(tabs.indexOf(tab),false,true,true);
 });
 nav.addEventListener('keydown',event=>{
   const tab=event.target.closest('a[data-view]');
   if(!tab||!nav.contains(tab))return;
   const index=tabs.indexOf(tab);
   const actions={ArrowLeft:(index-1+tabs.length)%tabs.length,ArrowRight:(index+1)%tabs.length,Home:0,End:tabs.length-1,' ':index};
   if(!(event.key in actions))return;
   event.preventDefault();
   select(actions[event.key],true,true,true);
 });
 addEventListener('hashchange',()=>{const index=indexByHash();if(index>=0)select(index)});
 intro();
 watchSections();
})();

