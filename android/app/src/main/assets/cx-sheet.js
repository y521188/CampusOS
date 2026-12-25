// The expression is also used as the preflight for a separately approved
// draft. DOM nodes and existing answer values never leave this closure.
(function inspect() {
  'use strict';
  if (window !== top || document.visibilityState!=='visible' ||
      !/^https:\/\/(?:mooc1|mooc1-1|mooc2-ans)\.chaoxing\.com$/.test(location.origin) ||
      !/\/(?:work|homework|doWork)/i.test(location.pathname) ||
      /exam|kaoshi|submit|passport|login|testpaper/i.test(location.pathname+location.search) ||
      document.querySelector('input[type=password],input[autocomplete=one-time-code],.examTimer,.exam_time,#examTime,'+
          '.exam-countdown,[class*=countdown i],[id*=countdown i],.timeLimit,#timeLimit,.examPaper,[aria-modal=true]')) return null;
  function visible(e) {
    if(!e||!e.isConnected||!e.getClientRects().length)return false;
    for(let n=e;n;n=n.parentElement){
      const s=getComputedStyle(n);
      if(n.hidden||n.getAttribute('aria-hidden')==='true'||s.display==='none'||
          s.visibility!=='visible'||s.opacity==='0')return false;
    }
    return true;
  }
  const nodes=(e,q)=>[...e.querySelectorAll(q)];
  let partial=false;
  const excluded='input,textarea,select,script,style,[contenteditable],.student-name,.answer,.mark_answer,.correctAnswer,.studentAnswer';
  function text(e) {
    if(!visible(e))return '';
    if(e.closest(excluded)||nodes(e,'*').some(n=>!visible(n)||n.matches(excluded))){
      partial=true;
      return '';
    }
    return (e.innerText||'').replace(/\s+/g,' ').trim();
  }
  const safe=t=>t.length<=1800&&!/https?:|@|cookie|token|bearer|密码|验证码|密钥|学号|身份证|账号|姓名|sk-|\d{11}|\p{Cf}|[\x00-\x1f]/iu.test(t);
  const label=text(document.querySelector('.work-title,.workTitle,.work_name,.workName,.mark_title,.mark_title h2,h1'));
  const title=label||String(document.title||'').trim();
  if(!title||title.length>120||!safe(title)||/考试|测验|限时|计时|独立完成|exam|quiz|timed/i.test(title) ||
    /剩余时间|限时作答|考试中|倒计时|须独立完成|禁止使用.{0,6}(AI|人工智能)|time remaining|timed assignment/i.test(document.body.innerText))return null;
  const rows=nodes(document,'.questionLi,.TiMu,.question-item,.questionItem,.mark_item')
    .filter(e=>!e.parentElement?.closest('.questionLi,.TiMu,.question-item,.questionItem,.mark_item'));
  if(!rows.length||rows.length>100)return null;
  let length=0;
  const questions=[];
  for(let i=0;i<rows.length;i++){
    const row=rows[i];
    const h=row.querySelector('.mark_name,.Zy_TItle,.question-title,.stem');
    const stem=text(h);
    const parts=nodes(row,'[role=radio],[role=checkbox]');
    const opts=parts.length?parts:nodes(row,'.Zy_ulTop li,.option-item,.answer_p');
    const options=opts.map(e=>text(e.querySelector('.answer_p,.option-text')||e));
    const formula=nodes(row,'math,[data-latex],.MathJax,.katex,img[alt],img[title]')
      .filter(e=>visible(e)&&!e.closest(excluded)&&e.closest('.mark_name,.Zy_TItle,.question-title,.stem,.answer_p,.option-text,[role=radio],[role=checkbox]'))
      .map(e=>e.getAttribute('data-latex')||e.getAttribute('alt')||e.getAttribute('title')||
        text(e)).filter(Boolean).join(' · ');
    const images=nodes(row,'img').filter(visible).length;
    const media=!!images||!!row.querySelector('canvas,svg,audio,video,iframe,math,.MathJax,.katex');
    const hiddenFont=[row,...nodes(row,'span,p,font,div')].some(e=>
      /cxsecret|font-cx|ans[-_]?secret|encrypt|font[-_]?secret|secret[-_]?font/i.test(e.className+' '+getComputedStyle(e).fontFamily));
    if(!visible(row)||!visible(h)||hiddenFont||(!stem&&!media)||!safe(stem)||!safe(formula)||
       opts.length>10||options.some(t=>!safe(t))||images>20){partial=true;continue;}
    const kind=stem.match(/单选题|多选题|判断题|填空题|简答题|论述题|计算题|名词解释/)?.[0]||'其他题型';
    const selector='.checked,.selected,:checked,[aria-checked=true],[aria-selected=true],[aria-pressed=true]';
    const answered=opts.some(e=>e.matches(selector)||e.querySelector(selector))||
      !!row.querySelector('input:checked,.answer,.mark_answer,.correctAnswer,.studentAnswer')||
      nodes(row,'textarea,[contenteditable=true]').some(e=>!!(e.value||e.innerText||'').trim());
    const n=stem.match(/^(\d{1,3})\s*[.．、:：\s]/);
    const writable=!!n&&Number(n[1])===i+1&&!media&&!formula&&!answered&&label!==''&&
      row.matches('.questionLi')&&/^(单选题|判断题|多选题)$/.test(kind)&&
      parts.length>=2&&parts.length<=8&&(kind!=='判断题'||parts.length===2)&&
      parts.every((e,j)=>visible(e)&&options[j]&&e.matches('div.answerBg')&&
        e.getAttribute('role')===(kind==='多选题'?'checkbox':'radio')&&
        text(e.querySelector('.num_option,.num_option_dx')).toUpperCase()===String.fromCharCode(65+j)&&
        !e.closest('a,button,[role=button],[disabled],[aria-disabled=true]'));
    const q={number:i+1,stem,kind,options,images,formula,media,answered,writable};
    length+=JSON.stringify(q).length;
    if(length>64000){partial=true;break;}
    questions.push(q);
  }
  if(!questions.length)return null;
  if(partial || !/作业|homework|assignment/i.test(title) ||
     document.querySelector('iframe,.completed,.submitted,.mark_answer,.correctAnswer')){
    for(const q of questions)q.writable=false;
  }
  return {kind:'sheet',title,questions,partial};
})()
