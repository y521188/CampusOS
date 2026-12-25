// Navigation evidence only. Never serialize text, form values, URLs or account identifiers.
(() => {
  const host = location.hostname;
  if (location.protocol !== 'https:' || (location.port && location.port !== '443') ||
      !['passport2.chaoxing.com','i.chaoxing.com','i.mooc.chaoxing.com','mooc1.chaoxing.com',
        'mooc1-1.chaoxing.com','mooc2-ans.chaoxing.com','u.unipus.cn','uai.unipus.cn',
        'sso.unipus.cn','www.icourse163.org'].includes(host)) return 'unknown';
  const visible = el => {
    if (!el.getClientRects().length) return false;
    for (let p = el; p; p = p.parentElement) {
      const css = getComputedStyle(p);
      if (p.hidden || css.display === 'none' || css.visibility !== 'visible' ||
          css.opacity === '0' || p.getAttribute('aria-hidden') === 'true') return false;
    }
    return true;
  };
  const has = selector => [...document.querySelectorAll(selector)].some(visible);
  const controls = [...document.querySelectorAll('a,button,[role=button],[role=menuitem],nav li,header span,.login,.logout')];
  const label = pattern => controls.some(el => visible(el) &&
    pattern.test((el.innerText || '').trim().replace(/\s+/g, '')));
  if (host === 'u.unipus.cn' && has('#SignIn')) return 'signIn';
  if (has('input[type=password],input[autocomplete="one-time-code"]') ||
      label(/^(?:立即登录|登录|登录\/注册|登录注册|扫码登录|账号登录|登录帐号|登录账号|SignIn|LogIn)$/i)) return 'signIn';
  if (host === 'passport2.chaoxing.com' || host === 'sso.unipus.cn') return 'unknown';
  const logout = label(/^(退出登录|安全退出|注销登录|LogOut|SignOut)$/i);
  const personal = label(/^(个人中心|个人空间|我的课程|我的学习|我的班级|我学的课|MyCourses|MyLearning)$/i);
  switch (host) {
    case 'i.chaoxing.com':
    case 'i.mooc.chaoxing.com':
    case 'mooc1.chaoxing.com':
    case 'mooc1-1.chaoxing.com':
    case 'mooc2-ans.chaoxing.com':
      if (logout || has('li[onclick*="goTask"],a[href*="stucourse"],a[href*="studentcourse"]') ||
          (host === 'i.mooc.chaoxing.com' && /^\/space\/index(?:\.shtml)?\/?$/.test(location.pathname) &&
           label(/^课程$/) && has('iframe'))) return 'observed';
      break;
    case 'u.unipus.cn':
    case 'uai.unipus.cn':
      if (logout || (personal && has('.user-info,.user-avatar,.avatar,.user-name,.userInfo,.class-list'))) return 'observed';
      break;
    case 'www.icourse163.org':
      if (logout || (personal && has('.u-userCard,.u-navUserinfo,.user-info,.user-avatar,.userName,.avatar,.m-userinfo'))) return 'observed';
      break;
  }
  return 'unknown';
})()
