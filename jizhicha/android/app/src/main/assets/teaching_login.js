function teachingLoginShown(el) {
  if (el.hidden || el.closest('[hidden],[inert],[aria-hidden="true"]')) return false;
  const rect = el.getBoundingClientRect();
  if (rect.width <= 0 || rect.height <= 0) return false;
  for (let n = el; n && n !== document.body; n = n.parentElement) {
    const style = getComputedStyle(n);
    if (style.visibility !== 'visible' || style.opacity === '0' || style.display === 'none') return false;
  }
  return true;
}

function teachingLoginVisible(el) {
  return !el.disabled && !el.closest('[aria-disabled="true"]') && teachingLoginShown(el);
}

function teachingLoginElements(parent, selector) {
  return Array.from(parent.querySelectorAll(selector)).filter(teachingLoginVisible);
}

// CSS Modules 的后缀随构建变化，只匹配完整类名前缀，不匹配 PCLogin 等其他组件。
function teachingLoginParts(parent, prefix) {
  return teachingLoginElements(parent, '[class*="' + prefix + '"]').filter(el =>
    Array.from(el.classList).some(name => name.startsWith(prefix)));
}

function teachingLoginHint(el) {
  return ['placeholder', 'aria-label', 'name', 'autocomplete', 'id']
    .map(k => el.getAttribute(k) || '').join(' ');
}

function teachingLoginRoute() {
  return /^#\/user\/login\/?(?:\?[^#]*)?$/.test(location.hash);
}

function teachingLoginView() {
  if (window.top !== window || location.origin !== 'https://jpv2-2.mycospxk.com' ||
      !teachingLoginRoute() ||
      !/^\/wx\/(?:ver\d+\.\d+\.\d+\/)?index\.html$/.test(location.pathname) || !document.body) return null;
  const text = document.body.innerText;
  const compact = text.replace(/[\s\u200b]+/g, '');
  if (!compact.includes('登录') || /重置密码|设置新密码|修改密码|请先选择教师|确认并提交/.test(compact)) return null;
  const roots = teachingLoginParts(document, 'Login_root-');
  if (roots.length > 1) return null;
  const root = roots[0] || document;
  const rows = teachingLoginElements(root, '.collegeItem');
  if (rows.length) {
    if (!roots.length || rows.length !== 1) return null;
    const labels = teachingLoginParts(rows[0], 'Login_college-');
    if (labels.length !== 1) return null;
    const label = labels[0].innerText.trim();
    const panels = teachingLoginParts(root, 'Login_collegeModal-').filter(el =>
      Array.from(el.classList).some(name => name.startsWith('Login_show-')));
    if (panels.length > 1) return null;
    return {root, row: rows[0], panel: panels[0], school: /^(?:请)?选择学校$/.test(label) ? '' : label};
  }
  // 旧版只读校名控件只用于核对，绝不把普通账号框当成选校器。
  const schools = teachingLoginElements(root, 'input').filter(el => el.readOnly && el.type === 'text' &&
    /学校|院校|school/i.test(teachingLoginHint(el)) && !/账号|学号|密码|username|password/i.test(teachingLoginHint(el)));
  const matches = schools.length ? schools.every(el => el.value.trim() === '湖南科技学院') :
    !roots.length && text.split(/\r?\n/).some(line => line.trim() === '湖南科技学院');
  return {root, school: matches ? '湖南科技学院' : ''};
}

// 选校抽屉收起后仍在屏幕右边。WebView 可能为搜索框保留焦点，
// 把整个文档横向卷到抽屉处。只在校名已确认、抽屉已关闭时归位。
function teachingLockHorizontalScroll(view) {
  if (!view?.row || view.panel || view.school !== '湖南科技学院') return;
  const focused = document.activeElement;
  if (focused?.tagName === 'INPUT' && view.root.contains(focused) &&
      focused.closest('[class*="Login_collegeModal-"]') &&
      focused.getAttribute('placeholder') === '搜索学校') focused.blur();

  // 样式随登录组件卸载，显式打开的选校抽屉及后续问卷不受影响。
  if (document.head && !view.root.querySelector('style[data-teaching-login-layout]')) {
    const style = document.createElement('style');
    style.setAttribute('data-teaching-login-layout', '');
    const closed = ':has(style[data-teaching-login-layout]):not(:has([class*="Login_collegeModal-"][class*="Login_show-"]))';
    style.textContent = `html${closed},body${closed}{overflow-x:hidden!important}`;
    view.root.appendChild(style);
  }
  for (let el = view.row.parentElement; el; el = el.parentElement) {
    if (el.scrollLeft) el.scrollLeft = 0;
  }
  if (window.scrollX) window.scrollTo(0, window.scrollY);
}

function fillTeachingLogin(account) {
  'use strict';
  try {
    const view = teachingLoginView();
    if (!view) return 'page';
    if (view.school !== '湖南科技学院' || view.panel) return 'school';
    if (teachingLoginParts(view.root, 'Login_login_two_password-').length) return 'fields';
    const inputs = teachingLoginElements(view.root, 'input');
    const hint = teachingLoginHint;
    const passwords = inputs.filter(el => el.type === 'password' && !el.readOnly);
    const users = inputs.filter(el => /^(text|tel|number|email)$/.test(el.type) && !el.readOnly &&
      /学号|工号|账号|帐号|用户名|手机号|登录名|username|student.?id|account|login.?name/i.test(hint(el)) &&
      !/搜索|验证码|短信|captcha|one-time-code/i.test(hint(el)));
    if (passwords.length !== 1 || users.length !== 1) return 'fields';
    const user = users[0], pass = passwords[0];
    if (pass.form !== user.form || /new-password|确认密码|重复密码/.test(hint(pass))) return 'fields';
    if (pass.form && new URL(pass.form.action, location.href).origin !== location.origin) return 'page';
    if (!account) return 'ready';
    if (typeof account.username !== 'string' || typeof account.password !== 'string' ||
        !account.username.trim() || !account.password ||
        (user.maxLength > 0 && account.username.length > user.maxLength) ||
        (pass.maxLength > 0 && account.password.length > pass.maxLength)) return 'fields';
    const set = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
    // 只写入两个已识别的输入框，不读取或返回其内容，也不触发表单提交。
    for (const [el, value] of [[user, account.username], [pass, account.password]]) {
      if (el._valueTracker && typeof el._valueTracker.setValue === 'function') el._valueTracker.setValue('');
      set.call(el, value);
      el.dispatchEvent(new Event('input', {bubbles: true}));
      el.dispatchEvent(new Event('change', {bubbles: true}));
    }
    teachingLockHorizontalScroll(view);
    // 原生输入面板收起、网页露出时可能再发生一次焦点滚动。
    if (view.row && window.requestAnimationFrame) {
      const align = () => {
        if (document.hidden || !view.row.isConnected || !teachingLoginRoute()) return;
        const current = teachingLoginView();
        if (current?.row === view.row) teachingLockHorizontalScroll(current);
      };
      window.requestAnimationFrame(align);
      setTimeout(align, 400);
    }
    return 'filled';
  } catch (_) {
    return 'failed';
  }
}

async function prepareTeachingSchool(active, waitForView) {
  'use strict';
  const school = '湖南科技学院';
  const click = el => {
    if (!active() || el.tagName !== 'DIV' || !teachingLoginVisible(el) ||
        el.closest('a,button,label,[class*="Login_submit-"],[class*="Login_sliderVerify-"]')) return false;
    el.click();
    return true;
  };
  let opened = false, activated = false, searched = false, picked = false, switched = false;
  let aligned = false;
  let status = 'school';
  try {
    for (let i = 0; waitForView && i < 24; i++) {
      if (!active()) return 'page';
      const view = teachingLoginView();
      if (view && (view.row || view.school)) break;
      await new Promise(resolve => setTimeout(resolve, 100));
    }
    for (let i = 0; i < 50; i++) {
      if (!active()) return 'page';
      const view = teachingLoginView();
      if (!view) return 'page';
      if (view.school && view.school !== school) return 'school';
      if (view.school === school && !view.panel) {
        if (view.row) {
          teachingLockHorizontalScroll(view);
          const rect = view.row.getBoundingClientRect();
          const middle = rect.left + rect.width / 2;
          const inView = !window.scrollX && (!window.innerWidth ||
            (middle >= 0 && middle <= window.innerWidth));
          if (!aligned || !inView) {
            aligned = inView;
            await new Promise(resolve => setTimeout(resolve, 100));
            continue;
          }
        }
        status = fillTeachingLogin();
        if (status !== 'fields') return status;
        const modes = teachingLoginParts(view.root, 'Login_login_two_password-');
        if (modes.length > 1) return 'fields';
        if (modes.length && !switched) {
          const titles = teachingLoginParts(modes[0], 'Login_login_two_password_title-');
          if (titles.length !== 1 || titles[0].innerText.trim() !== '账号密码登录' || !click(modes[0])) return 'fields';
          switched = true;
        } else if (!switched && !picked) return 'fields';
      } else if (!view.row || (view.school && !picked)) {
        return 'school';
      } else if (!view.panel) {
        if (!opened && !picked) {
          if (!click(view.row)) return 'school';
          opened = true;
        } else if (activated && !picked) return 'school';
      } else if (!picked) {
        opened = true;
        const boxes = teachingLoginParts(view.panel, 'CollegeSelect_inputBack-');
        if (boxes.length > 1) return 'school';
        if (boxes.length === 1) {
          const inputs = teachingLoginElements(boxes[0], 'input');
          if (inputs.length > 1) return 'school';
          if (!inputs.length) {
            if (!activated && boxes[0].innerText.trim() === '输入学校名称搜索') {
              if (!click(boxes[0])) return 'school';
              activated = true;
            }
          } else {
            const input = inputs[0];
            if (input.type !== 'text' || input.readOnly || input.getAttribute('placeholder') !== '搜索学校') return 'school';
            const query = input.value.trim();
            if (query && query !== school) return 'school';
            if (!searched && !query) {
              if (!active()) return 'page';
              Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(input, school);
              input.dispatchEvent(new Event('input', {bubbles: true}));
              searched = true;
            } else if (query === school) {
              const lists = teachingLoginParts(view.panel, 'CollegeSelect_list-');
              if (lists.length > 1) return 'school';
              if (lists.length) {
                const exact = teachingLoginElements(lists[0], '.am-list-item')
                  .filter(row => row.innerText.trim() === school);
                if (exact.length > 1) return 'school';
                if (exact.length === 1) {
                  if (!click(exact[0])) return 'school';
                  picked = true;
                }
              }
            } else return 'school';
          }
        }
      }
      await new Promise(resolve => setTimeout(resolve, 100));
    }
    return status;
  } catch (_) {
    return 'failed';
  }
}

// 查找滑块手柄（兼容类名变体及无固定类名的左侧方块）。
function teachingFindSliderHandle(track, trackRect) {
  const byClass = teachingLoginElements(track, '[class*="thumb"]').concat(
    teachingLoginElements(track, '[class*="handle"]'),
    teachingLoginElements(track, '[class*="btn"]'),
    teachingLoginElements(track, '[class*="block"]'),
    teachingLoginElements(track, '[class*="handler"]'),
    teachingLoginElements(track, '[class*="arrow"]'),
  ).find(el => {
    const r = el.getBoundingClientRect();
    return r.width >= 20 && r.width <= Math.min(100, trackRect.width * 0.45) &&
      r.height >= 20 && r.height <= trackRect.height + 12 &&
      Math.abs(r.left - trackRect.left) <= 24;
  });
  if (byClass) return byClass;
  try {
    const candidates = Array.from(track.querySelectorAll('*')).filter(el => {
      if (!teachingLoginVisible(el)) return false;
      const r = el.getBoundingClientRect();
      return r.width >= 24 && r.width <= Math.min(100, trackRect.width * 0.45) &&
        r.height >= trackRect.height * 0.55 && r.height <= trackRect.height + 12 &&
        Math.abs(r.left - trackRect.left) <= 24;
    });
    candidates.sort((a, b) => a.getBoundingClientRect().left - b.getBoundingClientRect().left);
    return candidates[0] || null;
  } catch (_) {
    return null;
  }
}

function teachingSliderGeometry(root) {
  const scope = root || document;
  const containers = teachingLoginParts(scope, 'Login_sliderVerify-');
  let track = containers.find(el => {
    const r = el.getBoundingClientRect();
    return r.width >= 80 && r.height >= 20;
  }) || null;
  if (!track) {
    try {
      track = teachingLoginElements(scope, '[role="slider"]').find(el => {
        const r = el.getBoundingClientRect();
        return r.width >= 80 && r.height >= 20;
      }) || null;
    } catch (_) {
      track = null;
    }
  }
  if (!track) {
    try {
      const textContainers = Array.from(scope.querySelectorAll('div')).filter(el => {
        if (!teachingLoginVisible(el)) return false;
        const r = el.getBoundingClientRect();
        if (r.width < 120 || r.width > 420 || r.height < 28 || r.height > 90) return false;
        const compact = (el.innerText || '').replace(/[\s\u200b]+/g, '');
        return /按住滑块|拖动到最右侧|向右滑动/.test(compact);
      });
      textContainers.sort((a, b) => {
        const ra = a.getBoundingClientRect(), rb = b.getBoundingClientRect();
        return (ra.width * ra.height) - (rb.width * rb.height);
      });
      track = textContainers[0] || null;
    } catch (_) {
      track = null;
    }
  }
  if (!track) return null;
  const trackRect = track.getBoundingClientRect();
  const handle = teachingFindSliderHandle(track, trackRect);

  const dpr = Number(window.devicePixelRatio) > 0 ? Number(window.devicePixelRatio) : 1;
  const vw = window.innerWidth || document.documentElement?.clientWidth || trackRect.right;
  const vh = window.innerHeight || document.documentElement?.clientHeight || trackRect.bottom;
  const clamp = (v, min, max) => Math.max(min, Math.min(max, v));

  const handleRect = handle ? handle.getBoundingClientRect() : null;
  const startXCss = handleRect
    ? handleRect.left + handleRect.width / 2
    : trackRect.left + Math.min(24, trackRect.width * 0.12);
  const endOffset = handleRect ? Math.min(14, handleRect.width * 0.3) : Math.min(12, trackRect.width * 0.06);
  const startYCss = handleRect
    ? handleRect.top + handleRect.height / 2
    : trackRect.top + trackRect.height / 2;
  const endXCss = Math.max(startXCss + 10, trackRect.right - endOffset);

  const startX = clamp(startXCss, 1, Math.max(1, vw - 1));
  const startY = clamp(startYCss, 1, Math.max(1, vh - 1));
  const endX = clamp(endXCss, startX + 1, Math.max(startX + 1, vw - 1));

  return {
    track,
    target: handle || track,
    dpr,
    vw,
    vh,
    startX,
    startY,
    endX,
    endY: startY,
    deviceStartX: Math.round(startX * dpr),
    deviceStartY: Math.round(startY * dpr),
    deviceEndX: Math.round(endX * dpr),
    deviceEndY: Math.round(startY * dpr),
  };
}

function teachingSliderPassed(root) {
  if (!teachingLoginRoute()) return true;
  const scope = root || document;
  const containers = teachingLoginParts(scope, 'Login_sliderVerify-');
  const targets = containers.length ? containers : (() => {
    const geom = teachingSliderGeometry(scope);
    return geom ? [geom.track] : [];
  })();
  if (!targets.length) return false;
  return targets.some(el => {
    const cls = Array.from(el.classList).join(' ').toLowerCase();
    const txt = (el.innerText || '').replace(/[\s\u200b]+/g, '');
    if (/success|passed|verified|done|complete/.test(cls) ||
      /验证成功|验证通过|已通过|校验成功/.test(txt) ||
      el.getAttribute?.('aria-checked') === 'true' ||
      el.getAttribute?.('data-verified') === 'true') {
      return true;
    }
    const tr = el.getBoundingClientRect();
    if (tr.width >= 80 && tr.height >= 20) {
      try {
        const moved = Array.from(el.querySelectorAll('*')).some(child => {
          if (!teachingLoginVisible(child)) return false;
          const hr = child.getBoundingClientRect();
          return hr.width >= 20 && hr.width <= Math.min(100, tr.width * 0.45) &&
            hr.right >= tr.right - 12 && hr.left > tr.left + tr.width * 0.6;
        });
        if (moved) return true;
      } catch (_) {}
    }
    return false;
  });
}

function getTeachingSliderBounds() {
  const dpr = Number(window.devicePixelRatio) > 0 ? Number(window.devicePixelRatio) : 1;
  try {
    const view = teachingLoginView();
    if (!view) return {status: 'page', dpr};
    teachingLockHorizontalScroll(view);
    if (teachingSliderPassed(view.root)) return {status: 'passed', dpr};
    const geom = teachingSliderGeometry(view.root);
    if (!geom) return {status: 'missing', dpr};
    return {
      status: 'ready',
      startX: geom.startX,
      startY: geom.startY,
      endX: geom.endX,
      endY: geom.endY,
      vw: geom.vw,
      vh: geom.vh,
      dpr: geom.dpr,
    };
  } catch (_) {
    return {status: 'missing', dpr};
  }
}

function teachingDispatchPointer(target, type, x, y, dpr) {
  const base = {
    bubbles: true,
    cancelable: true,
    composed: true,
    clientX: x,
    clientY: y,
    screenX: x * dpr,
    screenY: y * dpr,
    buttons: type === 'pointerup' || type === 'mouseup' ? 0 : 1,
  };
  if (typeof PointerEvent === 'function' && type.startsWith('pointer')) {
    target.dispatchEvent(new PointerEvent(type, {
      ...base,
      pointerId: 1,
      pointerType: 'touch',
      isPrimary: true,
    }));
    return;
  }
  if (typeof MouseEvent === 'function') {
    const map = {pointerdown: 'mousedown', pointermove: 'mousemove', pointerup: 'mouseup'};
    target.dispatchEvent(new MouseEvent(map[type] || type, base));
  }
}

function teachingDispatchTouch(target, type, x, y, dpr) {
  if (typeof TouchEvent !== 'function' || typeof Touch !== 'function') return;
  try {
    const touch = new Touch({
      identifier: 1,
      target,
      clientX: x,
      clientY: y,
      pageX: x + (window.scrollX || 0),
      pageY: y + (window.scrollY || 0),
      screenX: x * dpr,
      screenY: y * dpr,
      radiusX: 4,
      radiusY: 4,
      force: type === 'touchend' ? 0 : 0.6,
    });
    const list = type === 'touchend' ? [] : [touch];
    target.dispatchEvent(new TouchEvent(type, {
      bubbles: true,
      cancelable: true,
      composed: true,
      touches: list,
      targetTouches: list,
      changedTouches: [touch],
    }));
  } catch (_) {}
}

async function dragTeachingSlider(active, options) {
  'use strict';
  const opts = options || {};
  const maxRetries = Math.max(1, Math.min(5, Number(opts.maxRetries) || 3));
  const durationMs = Math.max(250, Math.min(2000, Number(opts.durationMs) || 650));
  const timeoutMs = Math.max(1500, Math.min(15000, Number(opts.timeoutMs) || 8000));
  const deadline = Date.now() + timeoutMs;
  const easeInOutCubic = t => t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2;
  try {
    const view = teachingLoginView();
    if (!view) return {status: 'page', attempts: 0, dpr: 1};
    const root = view.root;
    if (teachingSliderPassed(root)) {
      return {status: 'passed', attempts: 0, dpr: Number(window.devicePixelRatio) || 1};
    }
    for (let attempt = 1; attempt <= maxRetries; attempt++) {
      if (!active() || Date.now() >= deadline) {
        return {status: 'timeout', attempts: attempt - 1, dpr: Number(window.devicePixelRatio) || 1};
      }
      const geom = teachingSliderGeometry(root);
      if (!geom) {
        return {status: teachingSliderPassed(root) ? 'passed' : 'missing', attempts: attempt - 1, dpr: Number(window.devicePixelRatio) || 1};
      }
      const {target, dpr, startX, startY, endX} = geom;
      const dx = endX - startX;
      const steps = Math.max(18, Math.min(36, Math.round(durationMs / 24)));
      const stepDelay = Math.max(12, Math.round(durationMs / steps));
      teachingDispatchPointer(target, 'pointerdown', startX, startY, dpr);
      teachingDispatchPointer(target, 'mousedown', startX, startY, dpr);
      teachingDispatchTouch(target, 'touchstart', startX, startY, dpr);
      for (let i = 1; i <= steps; i++) {
        if (!active() || Date.now() >= deadline) {
          teachingDispatchPointer(document, 'pointerup', startX + dx * (i / steps), startY, dpr);
          teachingDispatchPointer(document, 'mouseup', startX + dx * (i / steps), startY, dpr);
          teachingDispatchTouch(target, 'touchend', startX + dx * (i / steps), startY, dpr);
          return {status: 'timeout', attempts: attempt, dpr};
        }
        const t = i / steps;
        const eased = easeInOutCubic(t);
        const jitterX = i === steps ? 0 : Math.sin(i * 1.7 + attempt) * 0.9;
        const jitterY = i === steps ? 0 : Math.sin(i * 2.3 + attempt) * 1.4;
        const x = startX + dx * eased + jitterX;
        const y = startY + jitterY;
        teachingDispatchPointer(document, 'pointermove', x, y, dpr);
        teachingDispatchPointer(document, 'mousemove', x, y, dpr);
        teachingDispatchTouch(target, 'touchmove', x, y, dpr);
        await new Promise(resolve => setTimeout(resolve, stepDelay));
      }
      teachingDispatchPointer(document, 'pointerup', endX, startY, dpr);
      teachingDispatchPointer(document, 'mouseup', endX, startY, dpr);
      teachingDispatchTouch(target, 'touchend', endX, startY, dpr);
      for (let check = 0; check < 6; check++) {
        if (!active()) return {status: 'page', attempts: attempt, dpr};
        if (teachingSliderPassed(root)) return {status: 'passed', attempts: attempt, dpr};
        await new Promise(resolve => setTimeout(resolve, 110));
      }
      if (attempt < maxRetries && Date.now() + 260 < deadline) {
        await new Promise(resolve => setTimeout(resolve, 260));
      }
    }
    return {status: 'failed', attempts: maxRetries, dpr: Number(window.devicePixelRatio) || 1};
  } catch (_) {
    return {status: 'failed', attempts: 0, dpr: Number(window.devicePixelRatio) || 1};
  }
}

async function submitTeachingLogin(active) {
  'use strict';
  try {
    if (typeof active !== 'function' || active() !== true) return {status: 'page'};
    const view = teachingLoginView();
    if (!view) return {status: 'page'};
    const hasChallenge = Array.from(document.querySelectorAll(
      '[class*="captcha" i],[id*="captcha" i],input[autocomplete="one-time-code"]'
    )).some(el => teachingLoginShown(el));
    if (hasChallenge) return {status: 'blocked'};
    let matches = teachingLoginElements(view.root, '[class*="Login_submit-"]').filter(el =>
      Array.from(el.classList).some(name => name.startsWith('Login_submit-')));
    if (!matches.length) {
      matches = Array.from(view.root.querySelectorAll('button')).filter(el =>
        el.type === 'submit' && teachingLoginShown(el));
    }
    if (matches.length !== 1) return {status: 'missing'};
    const btn = matches[0];
    if (btn.disabled || btn.closest('[aria-disabled="true"]')) return {status: 'disabled'};
    if (typeof active !== 'function' || active() !== true) return {status: 'page'};
    btn.click();
    for (let i = 0; i < 15; i++) {
      await new Promise(resolve => setTimeout(resolve, 100));
      if (!teachingLoginRoute()) return {status: 'left_login'};
      if (typeof active !== 'function' || active() !== true) return {status: 'page'};
    }
    return {status: 'submitted'};
  } catch (_) {
    return {status: 'page'};
  }
}

function teachingSessionState() {
  try {
    const keyRe = /token|session|auth|user|jwt/i;
    const check = store => {
      if (!store) return false;
      for (let i = 0; i < store.length; i++) {
        const k = store.key(i);
        if (k && keyRe.test(k) && String(store.getItem(k) || '').trim().length > 0) return true;
      }
      return false;
    };
    return {hasStorage: check(window.localStorage) || check(window.sessionStorage)};
  } catch (_) {
    return {hasStorage: false};
  }
}
