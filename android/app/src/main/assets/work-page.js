// One read of the active page. Never collect HTML, URLs, account data or answers.
(() => {
  const host = location.hostname;
  const cx = host === 'mooc1.chaoxing.com' || host === 'i.mooc.chaoxing.com';
  const u = host === 'u.unipus.cn' || host === 'uai.unipus.cn';
  const mooc = host === 'www.icourse163.org';
  const empty = state => ({state, items: []});
  if (location.protocol !== 'https:') return empty('unknown');
  const visible = el => {
    if (!el || !el.getClientRects().length) return false;
    for (let e=el; e; e=e.parentElement) {
      const css = getComputedStyle(e);
      if (css.visibility !== 'visible' || css.opacity === '0' || e.hidden ||
          e.getAttribute('aria-hidden') === 'true') return false;
    }
    return true;
  };
  if (host === 'passport2.chaoxing.com' || host === 'sso.unipus.cn' ||
      [...document.querySelectorAll('input[type=password]')].some(visible)) return empty('login');
  if (!cx && !u && !mooc) return empty('unknown');
  const text = el => visible(el) ? (el.innerText || '').trim().replace(/\s+/g, ' ') : '';
  const safe = str => str.length <= 120 && !/(?:https?:|@|cookie|token|bearer|密码|学号|姓名|账号|身份证|答案[:：]|密钥|sk-|[0-9]{8}|\p{Cf})/iu.test(str);
  const selectors = cx ? 'li[onclick*="goTask"], .work-list li, .work-item' :
    u ? '.homework-item, .assignment-item, .homework-list .task-item, .homework-list li, .homework-list .ant-table-tbody tr' :
    '.m-TestList .u-test, .m-TestList li, .m-HomeworkList li, .m-TestList .item, .u-TestChapter, .u-test';
  const items = [];
  let partial = !!document.querySelectorAll('iframe').length;
  for (const row of document.querySelectorAll(selectors)) {
    if (!visible(row)) continue;
    if (row.querySelector(selectors)) continue;
    if (items.length >= 60) { partial = true; break; }
    if (row.querySelector('input, textarea, [contenteditable], .answer, .student-name')) {
      partial = true; continue;
    }
    const state = text(row.querySelector('.status, .state, .submit-status, .test-status'));
    const attempts = mooc && state.match(/有效提交次数\s*[:：]?\s*(\d+)\s*\/\s*([1-9]\d*)/);
    const terminal = /已交|已提交|已完成|待批阅|已批阅|已评分|已过期|已截止|已结束/;
    const pending = /未提交|待提交|未完成|未开始|未作答|待完成|继续答题|去完成|去作答|待做|未交/;
    if (terminal.test(state) && pending.test(state)) { partial=true; continue; }
    if (terminal.test(state) || (attempts && Number(attempts[1]) > 0)) continue;
    if (!pending.test(state) && !attempts) { partial=true; continue; }
    const title = text(row.querySelector(cx ? '.work-title, p.work-name' :
      '.homework-name, .task-name, .assignment-title, .test-title'));
    const course = text(row.querySelector('.course-name, .course-title'));
    if (!title || !safe(title) || !safe(course)) { partial=true; continue; }
    const due = text(row.querySelector('.deadline, .end-time, .due-date')).match(/(?:截止(?:日期|时间)?|结束时间)\s*[:：]?\s*(\d{4})[-年/.](\d{1,2})[-月/.](\d{1,2})日?\s+(\d{1,2}):(\d{2})(?::(\d{2}))?(?![\d:])/);
    items.push({title,course,due:due ? due.slice(1).map(v=>Number(v||0)) : null});
  }
  // A page may be paginated, incomplete or rendered by a new client.
  return items.length ? {state:partial?'partial':'page',items} : empty('unknown');
})()
