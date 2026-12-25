// Called by the local browser on an explicit import. Read only visible list
// labels, never hrefs, handlers, account fields, hidden inputs or answer text.
(() => {
  'use strict';
  const origins = new Set(['mooc1','mooc1-1','mooc2-ans','i','i.mooc'].map(h=>'https://'+h+'.chaoxing.com'));
  const safePage = d => origins.has(d.location.origin) &&
    !/passport|login|exam|kaoshi|answer|submit/i.test(d.location.pathname) &&
    !d.querySelector('input[type=password],input[autocomplete=one-time-code],.examTimer,.questionLi,.TiMu');
  if (!safePage(document)) return null;
  const privateArea='input,textarea,select,script,style,[contenteditable],.student-name,.studentName,.student_name,'+
    '.user-name,.userName,.user_name,.answer,.studentAnswer,.mark_answer,.correctAnswer,[autocomplete]';
  function text(e) {
    if(!e||!visible(e))return '';
    // A course label can itself be a student name, sit inside a profile,
    // or include transparent text. Do not read any part of such a label.
    if(e.closest(privateArea)||[...e.querySelectorAll('*')].some(n=>!visible(n)||n.matches(privateArea))) {
      partial=true;
      return '';
    }
    return (e.innerText||'').replace(/\s+/g,' ').trim();
  }
  function visible(e) {
    if (!e.getClientRects().length) return false;
    for (let n=e; n; n=n.parentElement) {
      const s=n.ownerDocument.defaultView.getComputedStyle(n);
      if (n.hidden || n.getAttribute('aria-hidden')==='true' || s.display==='none' ||
          s.visibility!=='visible' || s.opacity==='0') return false;
    }
    return true;
  }
  const safe = t => !!t && t.length<=120 &&
    !/https?:|@|cookie|token|bearer|密码|验证[码]|姓名|账号|密钥|学号|身份证|答案[:：]|sk-|\d{8}|\p{Cf}|[\x00-\x1f]/iu.test(t);
  const courses=new Set(), tasks=[];
  let partial=false, count=0;
  const list='li[onclick*="goTask"],.work-list li,.work-item,.workList li,.work_ul li,li.workLi,.work-card';
  const course='.course-list .course-name,.course-cover + .course-info .course-name,.course .course-name,'+
    '.courseName,.course-cover .name,.course-cover + .course-info h3,.course-name a,.course-list .course-title,'+
    '.course-list h3,.courseItem .title,.course-list .courseName,.course-list .course_name';
  function addCourse(t) {
    if(!safe(t) || courses.size>=120) {partial=true;return;}
    courses.add(t);
  }
  function collect(d) {
    if(d.querySelector('.pagination,.pageList,.page-box,.paging,[rel=next],.load-more')) partial=true;
    for(const e of d.querySelectorAll(course)) {
      if(++count>1200){partial=true;return;}
      if(visible(e)&&!e.closest(list)) addCourse(text(e));
    }
    const current=text(d.querySelector('.course-header .course-name,.courseHead .courseName,.course-header h1'));
    if(current) addCourse(current);
    for(const row of d.querySelectorAll(list)){
      if(++count>1200||tasks.length>=120){partial=true;break;}
      if(!visible(row)||row.querySelector(list))continue;
      if(row.closest(privateArea)||row.querySelector(privateArea)){partial=true;continue;}
      const field=q=>text(row.querySelector(q));
      const state=field('.status,.state,.submit-status,.work-status,.workStatus,.work-state,.work_state,.statusTxt');
      if(/已交|已提交|已完成|待批阅|已批阅|已评分|已过期|已截止|已结束|^completed$|^submitted$/i.test(state))continue;
      if(!/^(未提交|待提交|未完成|未开始|未作答|待完成|继续答题|去完成|去作答|待做|未交|pending|unfinished|not submitted)$/i.test(state)){
        partial=true;continue;
      }
      const title=field('.work-title,.work-name,.workName,.work_title,.title,h3');
      const c=field('.course-name,.course-title,.courseName,.course_name')||current;
      if(!safe(title)||c&&!safe(c)){partial=true;continue;}
      if(c)addCourse(c);
      const due=field('.deadline,.end-time,.due-date,.work-time,.time,.endTime,.workTime')
        .match(/(?:截止(?:日期|时间)?|结束时间|deadline|due)\s*[:：]?\s*(\d{4})[-年/.](\d{1,2})[-月/.](\d{1,2})日?\s+(\d{1,2}):(\d{2})(?::(\d{2}))?(?![\d:])/i);
      tasks.push({title,course:c,due:due?due.slice(1).map(v=>Number(v||0)):null});
    }
  }
  collect(document);
  const frames=[...document.querySelectorAll('iframe')].filter(visible);
  if(frames.length>8)partial=true;
  for(const f of frames.slice(0,8)){
    try {
      const d=f.contentDocument;
      if(!d||d.location.origin!==location.origin||!safePage(d)){partial=true;continue;}
      collect(d);
    }catch(_){partial=true;}
  }
  return courses.size||tasks.length||partial?{kind:'catalog',courses:[...courses],tasks,partial}:null;
})()
