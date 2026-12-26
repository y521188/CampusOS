// Only compare a user's manual selection. Never activate an option or dispatch
// an event: a page listener can save or submit without a form submission.
(function verify(inspect, baseline, proposal) {
  'use strict';
  const denied={state:'blocked'};
  const now=inspect();
  if(!now||now.partial||now.kind!=='sheet'||!baseline||baseline.partial||baseline.kind!=='sheet'||
     now.title!==baseline.title||!Array.isArray(now.questions)||!Array.isArray(baseline.questions)||
     baseline.questions.length!==now.questions.length||!Array.isArray(proposal)||!proposal.length||
     proposal.length>100||document.visibilityState!=='visible'||!document.hasFocus()||
     document.querySelector('iframe,.completed,.submitted,.mark_answer,.correctAnswer'))return denied;
  const rows=[...document.querySelectorAll('.questionLi')];
  if(rows.length!==now.questions.length)return denied;
  const plan=new Map();
  for(const entry of proposal) {
    if(!Array.isArray(entry)||entry.length!==2)return denied;
    const [n,marks]=entry, original=baseline.questions[n-1];
    if(!Number.isInteger(n)||!original||original.number!==n||plan.has(n)||
       original.writable!==true||original.answered!==false||original.media||original.formula||
       !Array.isArray(original.options)||original.options.length<2||original.options.length>8||
       !['单选题','多选题','判断题'].includes(original.kind)||
       typeof marks!=='string'||!/^[A-H]{1,8}$/.test(marks)||
       [...new Set(marks)].sort().join('')!==marks||original.kind!=='多选题'&&marks.length!==1)return denied;
    if([...marks].some(c=>c.charCodeAt(0)-65>=original.options.length))return denied;
    plan.set(n,marks);
  }
  const checked='.checked,.selected,:checked,[aria-checked=true],[aria-selected=true],[aria-pressed=true]';
  function visible(element) {
    if(!element?.isConnected||!element.getClientRects().length)return false;
    for(let e=element;e;e=e.parentElement) {
      const style=getComputedStyle(e);
      if(e.hidden||e.getAttribute('aria-hidden')==='true'||style.display==='none'||
        style.visibility!=='visible'||style.opacity==='0')return false;
    }
    return true;
  }
  const ready=(e,type)=>visible(e)&&e.matches('div.answerBg')&&
    e.getAttribute('role')===(type==='多选题'?'checkbox':'radio')&&
    !e.closest('a,button,[role=button],[disabled],[aria-disabled=true],[contenteditable=true]')&&
    !e.querySelector('a,button,[type=submit],input,textarea,[role=button]');
  for(let i=0;i<rows.length;i++) {
    const q=now.questions[i],old=baseline.questions[i],n=i+1;
    if(!q||!old||q.number!==n||old.number!==n||q.stem!==old.stem||q.kind!==old.kind||
       q.media!==old.media||q.formula!==old.formula||JSON.stringify(q.options)!==JSON.stringify(old.options))return denied;
    if(!plan.has(n)){
      // Snapshots intentionally omit previous answers. Two "answered" flags
      // cannot distinguish an unchanged answer from a different selection.
      if(old.answered!==false||q.answered!==false)return denied;
      continue;
    }
    const buttons=[...rows[i].querySelectorAll('[role=radio],[role=checkbox]')];
    if(buttons.length!==q.options.length||!buttons.every((b,j)=>
      ready(b,q.kind)&&b.querySelector('.num_option,.num_option_dx')?.innerText.trim().toUpperCase()===String.fromCharCode(65+j)))return denied;
    const picked=buttons.map((b,j)=>b.matches(checked)||b.querySelector(checked)?String.fromCharCode(65+j):'').join('');
    if(!q.answered||picked!==plan.get(n))return denied;
  }
  return document.hasFocus()?{state:'verified',count:plan.size}:denied;
})
