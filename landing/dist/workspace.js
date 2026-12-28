(() => {
 'use strict';
 const query=matchMedia('(prefers-reduced-motion: reduce)');
 const effects=new Set();
 function reveal(element,delay=0){
   if(query.matches||!element.animate)return;
   const effect=element.animate([{opacity:.86,translate:'0 8px'},{opacity:1,translate:'0 0'}],{duration:280,delay,easing:'cubic-bezier(.2,.72,.28,1)'});
   effects.add(effect);const done=()=>effects.delete(effect);effect.finished.then(done,done);
 }
 function cancel(event){if(event.matches)for(const effect of effects)effect.cancel()}
 if(query.addEventListener)query.addEventListener('change',cancel);else if(query.addListener)query.addListener(cancel);
 if(!location.hash&&scrollY<100&&!query.matches){
   document.querySelectorAll('.hero-copy,.hero-shot').forEach((el,i)=>reveal(el,i*65));
 }
 const dialog=document.querySelector('.screen-dialog');
 if(dialog&&typeof dialog.showModal==='function'){
   const image=dialog.querySelector('img'),label=dialog.querySelector('h2'),original=dialog.querySelector('.screen-original'),close=dialog.querySelector('.screen-close');
   let trigger=null;
   document.addEventListener('click',event=>{
     const link=event.target.closest('a[href^="assets/showcase-"][href$=".png"]');
     if(!link||event.metaKey||event.ctrlKey||event.shiftKey||event.altKey||event.button!==0)return;
     event.preventDefault();trigger=link;
     const figure=link.closest('.product-shot')||link.closest('.story-row')?.querySelector('.product-shot');
     const preview=figure?.querySelector('img');
     const title=figure?.querySelector('figcaption span')?.textContent||'Экран фокуса · Mac';
     label.textContent=title;image.alt=preview?.alt||title;image.src=preview?.currentSrc||link.href;original.href=link.href;
     dialog.showModal();document.documentElement.classList.add('screen-dialog-open');close.focus();
   });
   close.addEventListener('click',()=>dialog.close());
   dialog.addEventListener('click',event=>{if(event.target===dialog)dialog.close()});
   dialog.addEventListener('close',()=>{document.documentElement.classList.remove('screen-dialog-open');trigger?.focus({preventScroll:true});image.removeAttribute('src');trigger=null});
 }
 if(!('IntersectionObserver' in window))return;
 const observer=new IntersectionObserver(entries=>{
   for(const entry of entries){if(entry.isIntersecting){observer.unobserve(entry.target);reveal(entry.target)}}
 },{threshold:.12});
 document.querySelectorAll('.story-row,.timer-section,.mobile-entry,.faq,.download').forEach(section=>observer.observe(section));
})();
