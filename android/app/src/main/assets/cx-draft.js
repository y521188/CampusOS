// A foreground native confirmation authorises a single sequence. Each invocation
// either selects ONE validated option or verifies the completed selection.
// Never invoke a form control, link, submit or page save handler.
(function step(inspect, baseline, proposal, offset, verifyOnly) {
  'use strict';
  const denied={state:'blocked'};
  const now=inspect();
  if(!now||now.partial||!baseline||baseline.partial||now.kind!=='sheet'||
     now.title!==baseline.title||baseline.questions.length!==now.questions.length||
     !Number.isInteger(offset)||offset<0||!Array.isArray(proposal)||!proposal.length||
     proposal.length>100||document.visibilityState!=='visible'||!document.hasFocus())return denied;
  const rows=[...document.querySelectorAll('.questionLi')];
  if(rows.length!==now.questions.length)return denied;
  const plan=new Map(),actions=[];
  for(const entry of proposal) {
    if(!Array.isArray(entry)||entry.length!==2)return denied;
    const [n,marks]=entry, original=baseline.questions[n-1];
    if(!Number.isInteger(n)||!original||original.number!==n||plan.has(n)||
       !original.writable||original.answered||original.media||
       !['单选题','多选题','判断题'].includes(original.kind)||
       typeof marks!=='string'||!/^[A-H]{1,8}$/.test(marks)||
       [...new Set(marks)].sort().join('')!==marks||original.kind!=='多选题'&&marks.length!==1)return denied;
    plan.set(n,marks);
    for(const c of marks) {
      if(c.charCodeAt(0)-65>=original.options.length)return denied;
      actions.push([n,c]);
    }
  }
  if(offset>actions.length||verifyOnly&&offset!==actions.length)return denied;
  const checked='.checked,.selected,:checked,[aria-checked=true],[aria-selected=true],[aria-pressed=true]';
  const dangerous=/submit|complete|finish|handin|commit|deliver|confirm|turnin|save|delete|location|https?:|交卷|提交|保存/i;
  const ready=(e,type)=>e&&e.isConnected&&e.getClientRects().length&&
    e.matches('div.answerBg')&&e.getAttribute('role')===(type==='多选题'?'checkbox':'radio')&&
    !e.closest('a,button,[role=button],[disabled],[aria-disabled=true],[contenteditable=true]')&&
    !e.querySelector('a,button,[type=submit],input,textarea,[role=button]')&&
    !e.hasAttribute('href')&&!dangerous.test(e.getAttribute('onclick')||'')&&
    getComputedStyle(e).pointerEvents!=='none';
  let target=null;
  for(let i=0;i<rows.length;i++) {
    const q=now.questions[i],old=baseline.questions[i],n=i+1;
    if(q.number!==n||old.number!==n||q.stem!==old.stem||q.kind!==old.kind||
       q.media!==old.media||q.formula!==old.formula||JSON.stringify(q.options)!==JSON.stringify(old.options))return denied;
    if(!plan.has(n)){
      if(q.answered!==old.answered)return denied;
      continue;
    }
    const buttons=[...rows[i].querySelectorAll('[role=radio],[role=checkbox]')];
    if(buttons.length!==q.options.length||!buttons.every((b,j)=>
      ready(b,q.kind)&&b.querySelector('.num_option,.num_option_dx')?.innerText.trim().toUpperCase()===String.fromCharCode(65+j)))return denied;
    const picked=buttons.map((b,j)=>b.matches(checked)||b.querySelector(checked)?String.fromCharCode(65+j):'').join('');
    const expected=actions.slice(0,offset).filter(a=>a[0]===n).map(a=>a[1]).join('');
    if(picked!==expected||(!picked&&!q.writable)||!!picked!==q.answered)return denied;
    if(actions[offset]?.[0]===n)target=buttons[actions[offset][1].charCodeAt(0)-65];
  }
  if(offset===actions.length)return {state:'verified',count:plan.size};
  if(!target||verifyOnly||!document.hasFocus())return denied;
  // Block default form submission for the synchronous option gesture as well.
  let stopped=false;
  const block=e=>{stopped=true;e.preventDefault();e.stopImmediatePropagation();};
  const guard=e=>{if(e.target!==target)block(e);};
  window.addEventListener('submit',block,true);
  window.addEventListener('click',guard,true);
  try {
    target.click();
    return stopped?denied:{state:'next'};
  } finally {
    window.removeEventListener('click',guard,true);
    window.removeEventListener('submit',block,true);
  }
})
