// Called exclusively by the native session. No page-to-native capability.
((expected, approvedAction) => {
  const reject = () => ({state:'unsupported'});
  const sites = {
    'mooc1.chaoxing.com':'chaoxing',
    'u.unipus.cn':'unipus',
    'uai.unipus.cn':'unipus',
    'www.icourse163.org':'mooc'
  };
  const campus = sites[location.hostname];
  if (!campus || location.protocol !== 'https:' || location.port || window.top !== window ||
      document.visibilityState !== 'visible' || document.querySelector('input[type=password]')) return reject();
  const visible = e => e && e.getClientRects().length && getComputedStyle(e).visibility === 'visible';
  const forms = Array.from(document.forms).filter(visible);
  if (forms.length !== 1) return reject();
  const form = forms[0];
  const action = new URL(form.action, location.href);
  if (action.href !== approvedAction || action.hash || action.origin !== location.origin || action.username || action.password || action.search ||
      !/(?:homework|assignment|\/work\/)/i.test(action.pathname) ||
      /exam|quiz|test|delete|draft|cancel/i.test(action.pathname) ||
      form.method !== 'post' || form.noValidate || (form.target && form.target !== '_self')) return reject();
  const title = (form.querySelector('h1,h2,.work-title,.assignment-title')?.innerText || '').trim();
  if (!title || title.length > 120 || /考试|测验|测试|互评|重交/.test(title) ||
      !/^(未提交|待提交)$/.test(form.querySelector('.status,.state')?.innerText || '')) return reject();
  const id = name => form.getAttribute('data-' + name + '-id');
  const ids = [id('user'),id('course'),id('work') || id('assignment')];
  if (ids.some(v=>!v || !/^[A-Za-z0-9_-]{1,80}$/.test(v))) return reject();
  const answers = [];
  let button = null;
  const names = new Set();
  for (const field of form.elements) {
    if (field.type === 'hidden') {
      // Never export session, CSRF or hidden response fields.
      if (!/^(?:_?csrf(?:token)?|_token)$/i.test(field.name)) return reject();
      continue;
    }
    if (field.type === 'submit') {
      if (button || field.disabled || !visible(field) || field.name ||
          !/^(提交作业|确认提交|正式提交)$/.test((field.innerText || field.value || '').trim()) ||
          ['formaction','formtarget','formmethod','formnovalidate','formenctype'].some(a=>field.hasAttribute(a))) return reject();
      button = field;
      continue;
    }
    if (field.hasAttribute('dirname') || field.wrap === 'hard' || !['text','textarea'].includes(field.type) || !visible(field) || field.disabled ||
        !/^(?:answer|response)[\w.-]{0,60}$/i.test(field.name) || names.has(field.name) ||
        !field.value.trim() || field.value.length > 8000 || answers.length >= 25) return reject();
    names.add(field.name);
    answers.push([field.name,field.value]);
  }
  if (!answers.length || !button || typeof form.requestSubmit !== 'function') return reject();
  if (!Number.isFinite(performance.timeOrigin)) return reject();
  const record = {campus,ids,title,path:action.pathname,documentId:performance.timeOrigin,answers};
  const snapshot = JSON.stringify(record);
  if (snapshot.length > 16000) return reject();
  if (expected === null) return {state:'preview',snapshot};
  if (expected !== snapshot || !form.checkValidity()) return reject();
  form.requestSubmit(button);
  // A cancelled event, network error or platform confirmation is still possible.
  return {state:'requested'};
})
