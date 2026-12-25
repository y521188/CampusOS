// Only the already rendered pixels of a same-origin exercise image. No links,
 // canvas exceptions, headers or page HTML are returned to the host.
(function image(number,index) {
  if(window!==top||document.visibilityState!=='visible'||!document.hasFocus()||
    !/^https:\/\/(?:mooc1|mooc1-1|mooc2-ans)\.chaoxing\.com$/.test(location.origin)||
    !/\/(?:work|homework|doWork)/i.test(location.pathname)||
    /exam|kaoshi|submit|passport|login|testpaper/i.test(location.pathname+location.search)||
    document.querySelector('input[type=password],.examTimer,[class*=countdown i],[id*=countdown i]'))return null;
  const selector='.questionLi,.TiMu,.question-item,.questionItem,.mark_item';
  const row=[...document.querySelectorAll(selector)].filter(e=>!e.parentElement?.closest(selector))[number-1];
  const img=[...(row?.querySelectorAll('img')||[])].filter(e=>e.getClientRects().length&&
    !e.hidden&&getComputedStyle(e).visibility==='visible'&&getComputedStyle(e).opacity!=='0')[index];
  if(!img||!img.complete||!img.closest('.mark_name,.Zy_TItle,.question-title,.stem,.answer_p,.option-text')||
    img.closest('a,.avatar,.user,.answer,.mark_answer,[aria-hidden=true],[hidden]')||
    !img.naturalWidth||!img.naturalHeight||img.naturalWidth*img.naturalHeight>12000000)return null;
  try {
    const c=document.createElement('canvas');
    const ratio=Math.min(1,1080/Math.max(img.naturalWidth,img.naturalHeight));
    c.width=Math.max(1,Math.round(img.naturalWidth*ratio));
    c.height=Math.max(1,Math.round(img.naturalHeight*ratio));
    const ctx=c.getContext('2d');
    ctx.fillStyle='white';
    ctx.fillRect(0,0,c.width,c.height);
    ctx.drawImage(img,0,0,c.width,c.height);
    const value=c.toDataURL('image/jpeg',0.88);
    return value.length<=400000&&value.startsWith('data:image/jpeg;base64,')?value.slice(23):null;
  }catch(_){return null;}
})
