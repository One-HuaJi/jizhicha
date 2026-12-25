// 仅适配已核对的评价等级页。页面改版就停止，不搜索其它“类似”按钮。
function teachingGradeDocument() {
  'use strict';
  const css = {
    counts: 'FinalSetScoreLevel_countInfo-',
    row: 'FinalSetScoreLevel_wrapClassName-',
    course: 'FinalSetScoreLevel_rowCourseName-',
    teacher: 'FinalSetScoreLevel_rowCourseTeacherName-',
    choose: 'FinalSetScoreLevel_listButton-',
    locked: 'FinalSetScoreLevel_listButtonDisabled-',
    selected: 'FinalSetScoreLevel_listButtonChecked-',
    sheet: 'FinalSetScoreLevel_modalWrap-',
    title: 'FinalSetScoreLevel_modalHeader-',
    subject: 'FinalSetScoreLevel_courseName-',
    instructor: 'FinalSetScoreLevel_courseTeacherName-',
    option: 'FinalSetScoreLevel_modalButton-',
    disabled: 'FinalSetScoreLevel_disabled-',
    checked: 'FinalSetScoreLevel_checked-',
  };
  const fail = status => { throw status; };
  // WebView 每次轮询都会重新注入脚本。防重标记归属当前 SPA 路由，不能只放在函数局部。
  const sessionKey = Symbol.for('jizhicha.teaching.grades.session');
  function session() {
    let current = globalThis[sessionKey];
    if (!current || current.url !== location.href) {
      current = {url: location.href, notices: new WeakSet()};
      globalThis[sessionKey] = current;
    }
    return current;
  }
  const compact = value => value.replace(/[\s\u200b]+/g, '');
  const text = node => (node.innerText ?? node.textContent ?? '').replace(/\s+/g, ' ').trim();
  // 只清理控件标签里的表情、图标、变体选择符等；名单键和说明中的标点保持原样。
  const label = node => text(node).replace(/\bicon[-_][a-z0-9_-]+$/i, '')
    .replace(/[^a-zA-Z0-9\u3400-\u9fff]/g, '');
  const rendered = (node, allowAriaHidden = false) => {
    if (!node.isConnected || !node.getClientRects().length) return false;
    for (let p = node; p; p = p.parentElement) {
      const style = getComputedStyle(p);
      if (p.hidden || (!allowAriaHidden && p.getAttribute('aria-hidden') === 'true') ||
          style.display === 'none' || style.visibility === 'hidden' ||
          style.visibility === 'collapse' || style.opacity === '0') return false;
    }
    return true;
  };
  const visible = node => rendered(node);
  const all = (root, selector) => Array.from(root.querySelectorAll(selector)).filter(visible);
  const hasPart = (node, prefix) => Array.from(node.classList).some(name => name.startsWith(prefix));
  const parts = (root, prefix, includeHidden = false) =>
    Array.from(root.querySelectorAll('[class*="' + prefix + '"]'))
      .filter(node => hasPart(node, prefix) && (includeHidden || visible(node)));
  // 部分只读版本仅保留 checked/disabled 样式，没有可编辑按钮的基础类。
  const gradeButtons = root => all(root, '[class*="FinalSetScoreLevel_listButton"]')
    .filter(b => hasPart(b, css.choose) || hasPart(b, css.selected) || hasPart(b, css.locked));
  function insidePart(node, prefix) {
    for (let p = node; p; p = p.parentElement) if (hasPart(p, prefix)) return true;
    return false;
  }
  const interactive = node => {
    const {left, top, width, height} = node.getBoundingClientRect();
    return getComputedStyle(node).pointerEvents !== 'none' && width > 0 && height > 0 &&
      left + width > 0 && top + height > 0 &&
      left < (globalThis.innerWidth ?? Infinity) && top < (globalThis.innerHeight ?? Infinity);
  };
  const hitAt = (rect, x = .5, y = .5) => document.elementFromPoint(
    rect.left + rect.width * x, rect.top + rect.height * y);
  // 普通容器或内嵌框架只有实际挡住选级控件时才算遮罩。
  function coversGrades(overlay) {
    const options = parts(document, css.option);
    const targets = options.length ? options :
      parts(document, css.choose).filter(button => label(button) === '选择');
    if (!targets.length) targets.push(...submitButtons(document));
    return targets.some(node => !overlay.contains(node) && interactive(node) &&
      overlay.contains(hitAt(node.getBoundingClientRect())));
  }
  const one = (root, cls) => {
    const nodes = parts(root, cls);
    if (nodes.length !== 1) fail('unsupported');
    return nodes[0];
  };
  const key = ({course, teacher}) => {
    if (typeof course !== 'string' || typeof teacher !== 'string' ||
        !compact(course) || !compact(teacher) || course.length > 240 || teacher.length > 100) {
      fail('unsupported');
    }
    return JSON.stringify([compact(course), compact(teacher)]);
  };
  const route = () => {
    if (location.origin !== 'https://jpv2-2.mycospxk.com' ||
        !/^\/wx\/(?:ver\d+\.\d+\.\d+\/)?index\.html$/.test(location.pathname) ||
        !/^#\/my-task-score-level\/(?:[^/?#]+\/){3}[^/?#]+\/?(?:\?[^#]*)?$/.test(location.hash)) {
      fail('unsupported');
    }
    if (!document.body || document.hidden) fail('interrupted');
    for (const node of all(document,
      'iframe,[class*="captcha" i],[id*="captcha" i],input[autocomplete="one-time-code"]')) {
      if (!interactive(node)) continue;
      if (node.matches('iframe')) {
        if (coversGrades(node)) fail('challenge');
        continue;
      }
      if (node.matches('input[autocomplete="one-time-code"]')) fail('challenge');
      if (!exposed(node)) continue;
      const controls = 'input,canvas,img,[role="slider"]';
      if (node.matches(controls) || all(node, controls).some(interactive) ||
          /验证码|安全验证|滑动验证/.test(text(node))) fail('challenge');
    }
  };
  const enabled = node => !node.disabled && !node.closest('[disabled],[inert],[aria-disabled="true"]') &&
    getComputedStyle(node).pointerEvents !== 'none';
  const markedLocked = button => hasPart(button, css.locked) || hasPart(button, css.disabled) ||
    button.disabled || button.matches('[disabled],[aria-disabled="true"]');
  function rowsLocked() {
    const buttons = gradeButtons(document);
    return buttons.length > 0 && buttons.every(markedLocked);
  }
  const submitButtons = root => all(root, 'button').filter(b => label(b) === '确认并提交');
  function remaining() {
    const header = one(document, css.counts).closest('header');
    if (!header) fail('unsupported');
    const match = /^您本次需要评价(\d{1,3})位教师课程[，,；;]各评价等级可选择人数为[：:](\d{1,3})优秀[、，,;；|｜/／·]?(\d{1,3})良好或合格或不合格$/.exec(compact(text(header)));
    if (!match) fail('unsupported');
    return {root: header.parentElement, total: Number(match[1]), excellent: Number(match[2]), good: Number(match[3])};
  }
  function readRows(elements, confirming, completed = false) {
    let selectedExcellent = 0, lockedCount = 0, filledCount = 0;
    const rows = new Map();
    for (const row of elements) {
      const buttons = gradeButtons(row);
      if (buttons.length !== 1) fail('changed');
      const button = buttons[0];
      const locked = completed || markedLocked(button);
      const value = label(button);
      const grade = value === '选择' ? '' : value;
      if (confirming && !grade) fail('incomplete');
      if (!['选择', '优秀', '良好'].includes(value) ||
          (!grade && (locked || !enabled(button) || hasPart(button, css.selected)))) fail('changed');
      if (locked) lockedCount++;
      if (grade) filledCount++;
      const item = {course: text(one(row, css.course)), teacher: text(one(row, css.teacher)), grade, locked};
      const id = key(item);
      if (rows.has(id)) fail('changed');
      if (grade === '优秀') selectedExcellent++;
      rows.set(id, {item, button});
    }
    return {rows, selectedExcellent, lockedCount, filledCount};
  }
  function snapshot(confirming = false) {
    route();
    // 从审核到填写之间，平台可能已经把名额页替换为完成页。只有完整、可逐行核对
    // 的等级才可当作当前方案已经锁定；仅显示人数不等于当前方案已生效。
    if (compact(document.body.textContent ?? text(document.body)).includes('您已完成')) {
      const done = completion();
      if (done) {
        if (!done.rows) fail('changed');
        return {...done, rows: new Map(done.rows.map(item => [key(item), {item}]))};
      }
    }
    const quotas = remaining();
    const {root, total} = quotas;
    const submit = submitButtons(root);
    const confirmEnabled = submit.length === 1 && enabled(submit[0]);
    const description = compact(text(root));
    if (!description.includes('请先选择教师课程等级再答卷') ||
        !/优秀[：:]?90[-~～—–－至]100分[，,、；;|｜/／]良好[：:]?75[-~～—–－至]90分/.test(description)) {
      fail('unsupported');
    }
    const elements = parts(root, css.row);
    if (!total || elements.length !== total || gradeButtons(document).length !== total) {
      fail('changed');
    }
    const {rows, selectedExcellent, lockedCount, filledCount} = readRows(elements, confirming);
    const filled = filledCount === total;
    // 未选完时提交按钮通常是禁用的；只确认页面结构，不操作提交按钮。
    if (!filled && submit.length !== 1) fail('unsupported');
    // 底栏禁用、消失或正在加载都不是提交成功的证据。
    const locked = filled && lockedCount === total;
    const original = locked && quotas.excellent === selectedExcellent && quotas.good === total - selectedExcellent;
    if (!original && quotas.excellent + quotas.good + filledCount !== total) fail('counts');
    const excellent = selectedExcellent + (original ? 0 : quotas.excellent);
    const state = locked ? 'locked' : filled ? 'filled' : lockedCount ? 'partial_locked' : 'editable';
    return {rows, total, excellent, state, locked, confirmEnabled: confirmEnabled && !locked};
  }
  // 提交后原有名额标题可能完全消失。只读明确的完成声明，不从倒计时、按钮或推算名额猜状态。
  function completion() {
    const body = compact(text(document.body));
    const messages = body.match(/您已完成\d{1,3}位教师课程评价等级设置/g);
    if (!messages) return null;
    if (messages.length !== 1 || body.includes('您本次需要评价') || submitButtons(document).length) fail('changed');
    if (!all(document, 'header,h1,h2,h3,section,p,div,span,strong').some(n =>
      !n.closest(modal + ',form') && !insidePart(n, css.row) &&
      /^您已完成\d{1,3}位教师课程评价等级设置[。.!！]?$/.test(compact(text(n))))) fail('changed');
    const total = Number(messages[0].match(/\d+/)[0]);
    if (!total) fail('changed');
    const result = {completed: true, total, state: 'locked', locked: true, confirmEnabled: false};
    if (all(document, '[aria-busy="true"],.am-activity-indicator').length) return {waiting: 'loading'};
    const elements = parts(document, css.row);
    const buttons = gradeButtons(document);
    if (!elements.length && !buttons.length) return result;
    if (elements.length > total || buttons.length > total) fail('changed');
    if (elements.length < total || buttons.length < total) return {waiting: 'loading'};
    const {rows, selectedExcellent} = readRows(elements, true, true);
    return {...result, excellent: selectedExcellent, rows: Array.from(rows.values(), row => row.item)};
  }
  function loading() {
    if (!text(document.body) || /^(?:加载中|正在加载)[.。…]*$/.test(compact(text(document.body)))) return true;
    if (all(document, '[aria-busy="true"],[role="progressbar"],.am-activity-indicator').length) return true;
    if (parts(document, css.counts).length !== 1) return false;
    const {total, root} = remaining();
    const rows = parts(root, css.row).length;
    const buttons = gradeButtons(document).length;
    return total > 0 && rows <= total && buttons <= rows && (rows < total || buttons < rows);
  }
  const pickerParts = (node, includeHidden) =>
    parts(node, css.title, includeHidden).length || parts(node, css.option, includeHidden).length;
  const alert = '[role="alertdialog"],.am-modal-alert-content,.ant-modal-confirm';
  const modal = '.am-modal-wrap,.ant-modal-wrap,.adm-modal,.adm-dialog,[role="dialog"],[aria-modal="true"],' + alert;
  const confirmLabel = /^(?:确定|确认|确认提交)$/;
  const noticeLabel = /^(?:\d+[sS秒](?:后(?:可点击)?)?)?我?知道了(?:\d+[sS秒]?(?:后(?:可点击)?)?)?$/;
  // 同一操作可能嵌套多层，保留最内层的可见文案，不选误含其他操作的外壳。
  function actions(root, pattern, includeHidden = false) {
    const matches = Array.from(root.querySelectorAll('button,a,[role="button"],div,span'))
      .filter(b => pattern.test(label(b)));
    return matches.filter(b => (includeHidden || visible(b)) &&
      !matches.some(other => other !== b && b.contains(other)));
  }
  function ready(button, pattern, allowAriaHidden = false) {
    if (!rendered(button, allowAriaHidden) ||
        button.closest('[disabled],[inert],[aria-disabled="true"],[aria-busy="true"]')) return false;
    for (let p = button; p; p = p.parentElement) {
      if (p.disabled || Array.from(p.classList).some(name => /disabled|loading/i.test(name))) return false;
    }
    const control = button.closest('button,a,[role="button"]');
    if (control) return pattern.test(label(control)) && interactive(control);
    // 自定义按钮的文字 span 可能是 pointer-events:none，检查同文案的外层操作。
    for (let p = button; p && pattern.test(label(p)); p = p.parentElement) {
      if (interactive(p)) return true;
    }
    return false;
  }
  // 文字可能是 pointer-events:none 的 span。点击真实控件，使只响应 target===currentTarget
  // 的组件收到事件。无语义标签时只升到同文案的直接操作层，不能点整页蒙层。
  function actionTarget(button, pattern) {
    const control = button.closest('button,a,[role="button"]');
    if (control) return control;
    const parent = button.parentElement;
    if (button.tagName === 'SPAN' && parent?.matches('div,span') &&
        pattern.test(label(parent)) && interactive(parent)) return parent;
    return button;
  }
  // 真实命中点允许落在同文案的父按钮上（内层 span 可能 pointer-events:none），
  // 不能把覆盖整个页面的遮罩当成命中了里面的文案。
  function hitAction(button, pattern) {
    const hit = hitAt(button.getBoundingClientRect());
    return button.contains(hit) || !!(hit?.contains(button) && pattern.test(label(hit)));
  }
  function enterRubric() {
    const current = session();
    if (current.advanced) return {waiting: 'entering_rubric'};
    if (sheet() || all(document, modal).some(d => interactive(d) && text(d) && label(d) !== '返回')) fail('dialog');
    const pattern = /^去答题$/;
    const targets = actions(document, pattern);
    if (!targets.length) return {waiting: 'loading'};
    if (targets.length !== 1) fail('changed');
    const button = targets[0];
    if (button.closest('form,label') || insidePart(button, css.row)) fail('changed');
    const anchor = button.closest('a');
    const href = anchor?.getAttribute('href');
    if (href && href !== '#') {
      const target = new URL(href, location.href);
      if (target.origin !== location.origin || target.pathname !== location.pathname ||
          !/^#\/my-task\/(?:details\/[^?#]+|answer-final-evaluate\/?)(?:\?[^#]*)?$/i.test(target.hash)) fail('changed');
    }
    const target = actionTarget(button, pattern);
    if (!ready(button, pattern) || !hitAction(target, pattern)) return {waiting: 'loading'};
    current.advanced = true;
    // 第一次打开课程可能被平台重定向到等级页。完成后允许重开这张卡，不清除提交凭证。
    delete globalThis[Symbol.for('jizhicha.teaching.rubric.navigation')];
    target.click();
    return {waiting: 'entering_rubric'};
  }
  function sheet() {
    // 首帧可能只有遮罩可命中，标题、选项尚未淡入；退出后残留的空壳不算面板。
    const panels = parts(document, css.sheet).filter(p => interactive(p) &&
      (pickerParts(p) || (pickerParts(p, true) && coversGrades(p))));
    if (panels.length > 1) fail('dialog');
    const panel = panels[0];
    if (dialogs(panel).length) fail('dialog');
    return panel;
  }
  function dialogs(panel) {
    const candidates = all(document, modal);
    const notice = candidates.length && noticeModal();
    return candidates.filter(dialog => {
      if (!interactive(dialog) || (panel && dialog.contains(panel)) ||
          parts(dialog, css.counts, true).length) return false;
      if (notice?.tip && dialog.contains(notice.button)) return false;
      // 选级层滑入时选项可能仍透明；按结构识别内层包装，不能忽略独立的二次弹窗。
      if (panel?.contains(dialog) && pickerParts(dialog, true)) return false;
      const controls = all(dialog, 'button,a,input,[role="button"]').filter(interactive);
      if (!controls.length && !text(dialog)) return false;
      if (!dialog.matches(alert) && !controls.length &&
          (insidePart(dialog, css.sheet) || parts(dialog, css.sheet, true).length)) return false;
      // 有的布局把固定底栏和悬浮返回键也包在容器中。它们不属于二次确认。
      if (!dialog.matches(alert) && ['返回', '取消确认并提交'].includes(label(dialog))) return false;
      // role / aria-modal 本身不能证明该容器在前景。提交前后也用同一套命中检查。
      if (coversGrades(dialog)) return true;
      if (panel?.contains(dialog) && dialog.matches(alert) && controls.length) return true;
      return controls.some(control => exposed(control)) || actions(dialog, confirmLabel).some(b => exposed(b));
    });
  }
  function option(panel, item) {
    // 滑入动画的首帧可能只有外层遮罩或仍透明的内容。等内容可见再校验。
    const options = parts(panel, css.option);
    if (!parts(panel, css.title).length || options.length < 4) return null;
    if (label(one(panel, css.title)) !== '选择评价等级' ||
        text(one(panel, css.subject)) !== item.course ||
        text(one(panel, css.instructor)) !== item.teacher) fail('changed');
    if (options.length !== 4 || options.map(label).join('|') !== '优秀|良好|合格|不合格') fail('unsupported');
    if (options.some(b => hasPart(b, css.checked))) fail('changed');
    const target = options.find(b => label(b) === item.grade);
    if (hasPart(target, css.disabled) || target.closest('[disabled],[aria-disabled="true"]')) {
      const {excellent, good} = remaining();
      fail((item.grade === '优秀' ? excellent : good) === 0 ? 'quota' : 'disabled');
    }
    if (!enabled(target)) return null;
    return target;
  }
  function exposed(node, afterScroll = false) {
    const rect = node.getBoundingClientRect();
    if (rect.width <= 0 || rect.height <= 0) return false;
    const hit = (x, y) => node.contains(hitAt(rect, x, y));
    return hit() || (afterScroll && (hit(.15, .5) || hit(.85, .5) || hit(.5, .15) || hit(.5, .85)));
  }
  // 草稿唯一写入点：只点击未选行或对应弹层内的两种等级，不提交。
  function press(node, expected, scrolled) {
    const isRow = expected === '选择';
    if (node.tagName !== 'DIV' || !hasPart(node, isRow ? css.choose : css.option) ||
        (isRow && markedLocked(node)) ||
        !['选择', '优秀', '良好'].includes(expected) || label(node) !== expected ||
        node.closest('button,a,form,label,[role="button"]') ||
        !visible(node) || !enabled(node)) fail('changed');
    if (!exposed(node, scrolled)) {
      if (!scrolled) node.scrollIntoView({block: 'center', inline: 'nearest', behavior: 'instant'});
      return false;
    }
    node.click();
    return true;
  }
  function noticeModal() {
    if (!compact(document.body.textContent ?? text(document.body)).includes('知道了')) return null;
    const matches = actions(document, noticeLabel, true);
    let buttons = matches.filter(b => rendered(b, true));
    // 标题已出现而操作尚未淡入时仍应等候；隐藏副本不能挡住前景操作。
    if (!buttons.length) buttons = matches.filter(b => {
      const wrapper = b.closest(modal);
      return wrapper && visible(wrapper) && label(wrapper).includes('提示');
    });
    if (buttons.length !== 1) return null;
    const button = buttons[0];
    // 有的组件把 role=dialog 放在整页、页脚或标题部件上，不等于实际说明框。
    let dialog = button.closest(modal);
    if (!dialog || !/^提示/.test(label(dialog)) || parts(dialog, css.counts, true).length ||
        pickerParts(dialog, true)) {
      dialog = button.parentElement;
      while (dialog && dialog !== document.body && !/^提示/.test(label(dialog))) dialog = dialog.parentElement;
    }
    if (!dialog || dialog === document.body || insidePart(button, css.row)) return null;
    const known = /感谢您参加本次学生评价.*改进教学的重要依据.*请根据自己的切身感受如实填答/.test(label(dialog));
    // 说明框可能与选级面板复用 modalHeader / modalButton，不能只看类名。
    if (parts(dialog, css.counts, true).length ||
        parts(dialog, css.title, true).some(n => !known || label(n) !== '提示') ||
        parts(dialog, css.option, true).some(n => !known || !n.contains(button)) ||
        dialog.querySelectorAll('input,canvas,iframe,[role="slider"]').length ||
        button.closest('form,label') || button.closest('a')?.getAttribute('href') ||
        /验证码|安全验证|滑动验证|确认并提交|放弃|删除|重置|取消|授权|同意|支付|签署/.test(compact(text(dialog))) ||
        Array.from(dialog.querySelectorAll('button,a,[role="button"]')).some(b =>
          rendered(b, true) && !b.contains(button) && !button.contains(b)) ||
        actions(dialog, confirmLabel, true).some(b => rendered(b, true))) return null;
    // aria-hidden 仅描述无障碍树。只有已知说明正文且确实可见、能被命中的操作可例外。
    if (!rendered(dialog, known) || (!known && button.closest('[aria-hidden="true"]'))) return null;
    return {dialog, button, tip: true, known};
  }
  function dismissNotice(notice = noticeModal()) {
    if (!notice) return false;
    const {dialog, button, known} = notice;
    const seen = session().notices;
    if (seen.has(dialog)) return true;
    const target = actionTarget(button, noticeLabel);
    // 倒计时可能另占一个 span；禁用、加载和未淡入时只等待。
    const readyNow = () => ready(button, noticeLabel, known) && hitAction(target, noticeLabel) &&
      !/[1-9]\d*[sS秒](?:后(?:可点击)?)?我?知道了|知道了[1-9]/.test(label(dialog));
    if (!readyNow()) return false;
    seen.add(dialog);
    // 仅在 click() 未派发事件时补发；动画尚未结束不代表点击失败，绝不能无条件双击。
    let delivered = false;
    const observe = () => { delivered = true; };
    target.addEventListener?.('click', observe, true);
    try {
      target.click();
    } catch (error) {
      if (!target.dispatchEvent) throw error;
    } finally {
      target.removeEventListener?.('click', observe, true);
    }
    if (!delivered && target.dispatchEvent && readyNow()) {
      target.dispatchEvent(new MouseEvent('click', {bubbles: true, cancelable: true, view: window}));
    }
    return true;
  }
  // 说明框可能在名单核对后才挂载。等待期间每次都重验任务和页面，不重放已发出的提交。
  async function waitNotice(notice, check, until = Date.now() + 16000) {
    while (notice) {
      check();
      if (Date.now() >= until) fail('timeout');
      dismissNotice(notice);
      await new Promise(resolve => setTimeout(resolve, 250));
      check();
      notice = noticeModal();
    }
  }
  function confirmation(dialogs) {
    const choices = actions(document, confirmLabel).filter(b => dialogs.some(d => d.contains(b)));
    if (choices.length > 1) fail('dialog');
    const button = choices[0];
    if (!button || !dialogs.every(d => d.contains(button)) || !ready(button, confirmLabel)) return null;
    const dialog = dialogs.filter(d => d.contains(button)).find(d => !dialogs.some(o => o !== d && d.contains(o)));
    if (!dialog || button.closest('form') || button.closest('a')?.getAttribute('href')) return null;
    const message = compact(text(dialog));
    if (!/等级/.test(message) || !/提交|确认|不能修改|不可修改|无法修改/.test(message) ||
        /撤销|删除|清空|放弃|退出|重新登录|验证码|支付|授权|安全验证/.test(message) ||
        all(dialog, 'input,textarea,select,iframe').length ||
        all(dialog, 'button,a,[role="button"]').some(b =>
          !(b.contains(button) || button.contains(b) || label(b) === '取消'))) return null;
    return hitAction(button, confirmLabel) ? button : null;
  }
  function precheck() {
    route();
    const notice = noticeModal();
    let roster;
    try {
      roster = snapshot();
    } catch (error) {
      // 说明框有时先于名单挂载；不能吞掉路由或验证阻断。
      if (!notice || !['unsupported', 'changed', 'counts'].includes(error)) throw error;
    }
    // 已锁定的完整名单只读，不操作残留弹窗，也无需等待消失。
    if (!roster?.locked) {
      if (notice) return {notice};
      if (sheet()) fail('dialog');
    }
    return {roster};
  }
  return {key, route, session, completion, loading, enterRubric, precheck, snapshot, sheet, option, press, submitButtons, dialogs, rowsLocked,
    noticeModal, dismissNotice, waitNotice, confirmation, enabled, exposed};
}

function readGradeRows(advance) {
  'use strict';
  try {
    const ui = teachingGradeDocument();
    ui.route();
    const current = ui.session();
    if (advance !== true) current.matchesCompleted = null;
    if (globalThis[Symbol.for('jizhicha.teaching.draft.inProgress')]) return {waiting: 'loading'};
    const pendingNotice = ui.noticeModal();
    if (pendingNotice) {
      ui.dismissNotice(pendingNotice);
      return {waiting: 'notice'};
    }
    const completed = ui.completion();
    if (completed) {
      if (!completed.completed) return completed;
      const view = JSON.stringify(completed);
      if (advance !== true) {
        const at = Date.now();
        current.matchesCompleted = candidate => Date.now() >= at && Date.now() - at <= 6000 && view === candidate;
        return completed;
      }
      if (!current.matchesCompleted?.(view)) return null;
      if (current.sent && (completed.total !== current.submittedTotal ||
          (completed.rows && !current.matchesSubmitted?.(completed.rows)))) return null;
      return ui.enterRubric();
    }
    if (advance === true) return null;
    if (ui.loading()) return {waiting: 'loading'};
    const {roster, notice} = ui.precheck();
    if (notice) {
      ui.dismissNotice(notice);
      return {waiting: 'notice'};
    }
    const {rows, ...info} = roster;
    return {...info, rows: Array.from(rows.values(), row => row.item)};
  } catch (_) {
    return null;
  }
}

async function applyTeachingGrades(plan, active, progress) {
  'use strict';
  const lock = Symbol.for('jizhicha.teaching.draft.inProgress');
  // 只回传固定阶段和错误码，绝不附带页面文本、行键或异常消息。
  let reason = 'precheck';
  if (globalThis[lock]) return {status: 'interrupted', count: 0, detail: 'lock', reason};
  globalThis[lock] = true;
  let count = 0;
  try {
    const ui = teachingGradeDocument();
    const revision = location.href;
    const current = ui.session();
    current.verified = null;
    const deadline = Date.now() + 60000;
    function check() {
      if (typeof active !== 'function' || active() !== true) throw 'interrupted';
      if (Date.now() >= deadline) throw 'timeout';
      if (location.href !== revision) throw 'changed';
      ui.route();
    }
    async function waitFor(read) {
      let end = Date.now() + 2000;
      let detail = 'timeout';
      while (Date.now() < end) {
        check();
        const notice = ui.noticeModal();
        if (notice?.tip && !ui.rowsLocked()) {
          await ui.waitNotice(notice, check);
          end = Date.now() + 2000;
          continue;
        }
        try {
          const result = read();
          if (result) return result;
          detail = 'timeout';
        } catch (error) {
          // 弹层动画期间可能暂时禁用；只重读，不点击禁用项，也不重放已完成的点击。
          if (error !== 'disabled' && error !== 'quota' && !(error === 'counts' && reason === 'readback')) throw error;
          detail = error;
        }
        await new Promise(resolve => setTimeout(resolve, 50));
      }
      throw detail;
    }
    check();
    if (!Array.isArray(plan?.rows) || !plan.rows.length || plan.rows.length > 999 ||
        !Number.isInteger(plan.excellent)) throw 'unsupported';
    const wanted = new Map();
    for (const item of plan.rows) {
      const id = ui.key(item);
      if (wanted.has(id) || !['优秀', '良好'].includes(item.grade)) throw 'unsupported';
      wanted.set(id, item);
    }
    if (plan.rows.filter(item => item.grade === '优秀').length !== plan.excellent) throw 'changed';
    // 重试时先核对整份草稿；执行中只允许当前这一行从空白变成计划值。
    let accepted;
    function verify(pending, initial) {
      check();
      const roster = initial || ui.snapshot();
      const {rows, total, excellent} = roster;
      if (total !== wanted.size || excellent !== plan.excellent) throw 'changed';
      const selected = new Set();
      for (const [id, {item}] of rows) {
        const target = wanted.get(id);
        if (!target || item.course !== target.course || item.teacher !== target.teacher ||
            (item.grade && item.grade !== target.grade)) throw 'changed';
        if (accepted && id !== pending && accepted.has(id) !== !!item.grade) throw 'changed';
        if (item.grade) selected.add(id);
      }
      const previous = count;
      accepted = selected;
      count = selected.size;
      if (count > previous && typeof progress === 'function') progress(count, total);
      return roster;
    }
    // 滚动后留一帧给固定栏和浮钮，重新校验名单与当前节点，不重复点击。
    function pressWhenReady(read, expected) {
      let scrolled = false;
      return waitFor(() => {
        const node = read();
        if (!node) return false;
        check();
        if (ui.press(node, expected, scrolled)) return true;
        scrolled = true;
        return false;
      });
    }
    let page = ui.precheck();
    if (page.notice) {
      await ui.waitNotice(page.notice, check);
      page = ui.precheck();
    }
    const initial = verify(null, page.roster);
    if (initial.locked) return {status: 'done', count, detail: 'locked'};
    for (const id of initial.rows.keys()) {
      if (accepted.has(id)) continue;
      const item = wanted.get(id);
      reason = 'open_picker';
      await pressWhenReady(() => {
        if (ui.sheet()) throw 'dialog';
        return verify().rows.get(id).button;
      }, '选择');
      reason = 'select_grade';
      await pressWhenReady(() => {
        const panel = ui.sheet();
        const target = panel && ui.option(panel, item);
        if (target) verify();
        return target;
      }, item.grade);
      reason = 'readback';
      await waitFor(() => {
        const locked = count + 1 === wanted.size && ui.rowsLocked();
        if (!locked && ui.sheet()) return false;
        verify(id);
        return accepted.has(id);
      });
    }
    const verified = verify();
    if (count !== wanted.size) throw 'changed';
    // 补齐最后一行就锁定的页面无需再提交；仅底栏暂时禁用不算逐行锁定。
    if (verified.locked) return {status: 'done', count, detail: 'locked'};
    if (!verified.locked && ui.sheet()) throw 'dialog';
    check();
    // 提交必须消费同一路由、同一轮完整回读的结果；仅比较数量不能发现两行互换。
    const grades = Array.from(verified.rows.values(), ({item}) => [item.course, item.teacher, item.grade]);
    current.total = grades.length;
    current.verified = rows => rows.length === grades.length && rows.every((item, i) =>
      item.course === grades[i][0] && item.teacher === grades[i][1] && item.grade === grades[i][2]);
    return {status: 'done', count};
  } catch (error) {
    if (error === 'counts') error = 'changed';
    if (['dialog', 'challenge', 'quota', 'disabled'].includes(error)) {
      return {status: 'blocked', count, detail: error, reason};
    }
    if (error === 'timeout') return {status: 'interrupted', count, detail: error, reason};
    const status = ['changed', 'interrupted'].includes(error) ? error : 'unsupported';
    return {status, count, detail: status, reason};
  } finally {
    delete globalThis[lock];
  }
}

// 仅由应用内确认且填写完成后的独立调用触发。提交和网页二次确认各最多点击一次。
async function confirmTeachingGrades(active) {
  'use strict';
  const lock = Symbol.for('jizhicha.teaching.draft.inProgress');
  let reason = 'before_submit';
  if (globalThis[lock]) return {status: 'blocked', detail: 'lock', reason};
  globalThis[lock] = true;
  try {
    const ui = teachingGradeDocument();
    const revision = location.href;
    ui.route();
    const current = ui.session();
    if (current.sent) throw 'already_sent';
    const verified = current.verified;
    const expectedTotal = current.total;
    current.verified = null;
    if (!verified) throw 'unverified';
    const delay = (ms = 80) => new Promise(resolve => setTimeout(resolve, ms));
    function check() {
      if (location.href !== revision) throw 'page';
      if (typeof active !== 'function' || active() !== true) throw 'interrupted';
      ui.route();
    }
    function submitButton() {
      check();
      const {confirmEnabled, rows, locked} = ui.snapshot(true);
      if (!verified(Array.from(rows.values(), ({item}) => item))) throw 'changed';
      if (locked) return null;
      const buttons = ui.submitButtons(document);
      if (buttons.length !== 1) throw 'missing';
      if (!confirmEnabled || !ui.enabled(buttons[0])) throw 'disabled';
      if (ui.noticeModal() || ui.sheet()) throw 'dialog';
      if (buttons[0].closest('a,form,label')) throw 'changed';
      return buttons[0];
    }
    // apply 和 confirm 之间也可能出现倒计时。先处理说明，之后重新核对整份名单。
    const noticeDeadline = Date.now() + 16000;
    const initialNotice = ui.noticeModal();
    if (initialNotice) await ui.waitNotice(initialNotice, check, noticeDeadline);
    const submit = submitButton();
    if (!submit) return {status: 'submitted'};
    if (!ui.exposed(submit)) {
      submit.scrollIntoView({block: 'center', inline: 'nearest', behavior: 'instant'});
      await delay();
      const refreshed = submitButton();
      if (!refreshed) return {status: 'submitted'};
      if (refreshed !== submit || !ui.exposed(submit, true)) throw 'obstructed';
    }
    reason = 'after_submit';
    current.sent = true;
    current.submittedTotal = expectedTotal;
    current.matchesSubmitted = verified;
    submit.click();

    let deadline = Date.now() + 4200;
    let confirmed = false, pending = false;
    while (true) {
      if (typeof active !== 'function' || active() !== true) throw 'interrupted';
      if (location.href.split('#')[0] === revision.split('#')[0] &&
          /^#\/my-task\/(?:details\/[^?#]+|answer-final-evaluate\/?)(?:\?[^#]*)?$/i.test(location.hash)) {
        return {status: 'left_grades'};
      }
      check();
      const notice = ui.noticeModal();
      if (notice) {
        const start = Date.now();
        await ui.waitNotice(notice, check, noticeDeadline);
        deadline += Date.now() - start;
        continue;
      }
      const dialogs = ui.dialogs();
      const completed = ui.completion();
      if (completed?.completed) {
        if (completed.total !== expectedTotal || (completed.rows && !verified(completed.rows))) throw 'changed';
        return {status: 'submitted'};
      }
      // 遮罩可能临时禁用整个背景；只有行自身标记锁定时，才优先于残留的确认框。
      const loading = completed || ui.loading();
      if (!loading) {
        const {locked, rows} = ui.snapshot(true);
        if (!verified(Array.from(rows.values(), ({item}) => item))) throw 'changed';
        if (locked) return {status: 'submitted'};
      }
      if (Date.now() >= deadline) {
        if (pending || dialogs.length) throw 'dialog';
        throw 'unconfirmed';
      }
      if (!confirmed && dialogs.length && !loading) {
        pending = true;
        const choice = ui.confirmation(dialogs);
        if (choice) {
          choice.click();
          confirmed = true;
          pending = false;
        }
      }
      await delay(Math.min(80, deadline - Date.now()));
    }
  } catch (error) {
    if (['missing', 'disabled', 'incomplete'].includes(error)) return {status: error, detail: error, reason};
    if (['unsupported', 'changed', 'counts', 'page'].includes(error)) return {status: 'page', detail: 'page', reason};
    const detail = ['dialog', 'challenge', 'interrupted', 'timeout', 'obstructed', 'unverified', 'already_sent', 'unconfirmed'].includes(error) ? error : 'interrupted';
    return {status: 'blocked', detail, reason};
  } finally {
    delete globalThis[lock];
  }
}
