// 填写、提交、切换教师分开调用，共用答卷路由和教师身份检查。
function teachingRubricDocument() {
  'use strict';
  const fail = status => { throw status; };
  const text = node => node.innerText ?? node.textContent ?? '';
  const compact = node => text(node).replace(/[\s\u200b]+/g, '');
  const label = node => text(node).replace(/[\r\n]+/g, '').trim();
  const all = (root, selector) => Array.from(root.querySelectorAll(selector)).filter(visible);
  const innermost = nodes => nodes.filter(node => !nodes.some(child => node !== child && node.contains(child)));
  const only = nodes => {
    if (nodes.length !== 1) fail('unsupported');
    return nodes[0];
  };
  const one = (root, selector) => only(all(root, selector));
  // CSS Modules 只核对类名开头；完成图标等状态标记不要求自身占据布局空间。
  const hasPart = (node, prefix) => Array.from(node.classList).some(name => name.startsWith(prefix));
  const partNodes = (root, prefix) => Array.from(root.querySelectorAll('[class*="' + prefix + '"]'))
    .filter(node => hasPart(node, prefix));
  const parts = (root, prefix) => partNodes(root, prefix).filter(visible);
  const part = (root, prefix) => only(parts(root, prefix));
  function closestPart(node, prefix, root) {
    for (let p = node; p && p !== root; p = p.parentElement) {
      if (hasPart(p, prefix)) return p;
    }
    return null;
  }
  function visible(node) {
    if (!node.isConnected || !node.getClientRects().length) return false;
    for (let p = node; p; p = p.parentElement) {
      const s = getComputedStyle(p);
      if (p.hidden || p.getAttribute('aria-hidden') === 'true' || s.display === 'none' ||
          s.visibility !== 'visible' || s.opacity === '0') return false;
    }
    return true;
  }
  function editable(node) {
    if (node.disabled || node.readOnly || node.matches(':disabled') ||
        node.closest('[inert],[aria-disabled="true"],[aria-readonly="true"],[readonly],a,button') ||
        getComputedStyle(node).pointerEvents === 'none') fail('blocked');
  }
  function route() {
    if (window.top !== window || location.origin !== 'https://jpv2-2.mycospxk.com' ||
        !/^\/wx\/(?:ver\d+\.\d+\.\d+\/)?index\.html$/.test(location.pathname) ||
        !/^#\/my-task\/(?:answer-final-evaluate\/?|details\/[^?#]+)(?:\?[^#]*)?$/i.test(location.hash)) {
      fail('unsupported');
    }
    if (!document.body || document.hidden || !visible(document.body)) fail('interrupted');
    if (all(document, 'iframe,[class*="captcha" i],[id*="captcha" i],input[autocomplete="one-time-code"]').length) {
      fail('challenge');
    }
  }
  const dialogs = () => all(document, '.ant-modal-wrap,.ant-modal,.am-modal-wrap,.am-modal,.adm-modal,.adm-dialog,' +
    '[role="dialog"],[role="alertdialog"],[aria-modal="true"],.ant-modal-confirm,[class*="TaskMainContent_score_level_tips_modal-"]');
  const reasons = () => [...parts(document, 'index_reason_modal-'), ...parts(document, 'index_score_range_change-')];
  const listing = () => /^#\/my-task\/details\//i.test(location.hash);
  const listVisible = body => listing() && body.includes('我的问卷') &&
    body.includes('未完成评价') && !parts(document, 'TaskMainContent_main-').length;
  const listError = body => /问卷类型[：:](?!期末评价)|加载失败|网络异常|请求失败|刷新重试/.test(body);
  const complete = tab => partNodes(tab, 'TaskMainContent_complete_icon-').length > 0;
  const auxiliary = name => /^课程题$|^助教-/.test(name);
  const avatarPrefix = 'TaskMainContent_headerImgDiv-';
  const activePrefix = 'TaskMainContent_active-';
  const tabsPrefix = 'TaskMainContent_subTab-';
  const activeTab = tab => hasPart(tab, activePrefix) || partNodes(tab, activePrefix).length > 0;
  function teacherTabs() {
    const tabs = [];
    for (const group of parts(document, tabsPrefix)) {
      for (const child of group.children) {
        const avatars = partNodes(child, avatarPrefix);
        tabs.push(...(avatars.length ? avatars : [child]));
      }
    }
    return tabs.filter(tab => !partNodes(tab, avatarPrefix).length && visible(tab) && compact(tab));
  }
  function identity() {
    const root = part(document, 'TaskMainContent_main-');
    const course = label(part(root, 'TaskMainContent_course_name_inner-'));
    const tabs = part(root, tabsPrefix);
    const active = part(tabs, activePrefix);
    const avatar = closestPart(active, avatarPrefix, tabs);
    const tab = avatar || active;
    const teacher = label(avatar ? one(avatar, 'p') : active);
    if (!course || !teacher || course.length > 240 || teacher.length > 100) fail('blocked');
    return {root, course, teacher, tab, pending: !auxiliary(teacher) && !complete(tab)};
  }
  // 这是答卷的分数范围提示，不是等级页的通用说明，也不是提交确认。
  function answerTip() {
    const layers = dialogs();
    const tips = innermost(layers.filter(d => /^答卷提示教师姓名[：:]/.test(compact(d)) &&
      /请按教师课程等级对应的分数范围进行评价/.test(compact(d))));
    if (tips.length !== 1 || !layers.every(d => d.contains(tips[0]))) return false;
    const tip = tips[0], values = parts(tip, 'TaskMainContent_tipsValue-').map(label);
    if (values.length !== 4 || tip.querySelector('input,textarea,select,iframe,form') ||
        /提交|授权|支付|验证码|放弃|删除/.test(compact(tip))) return false;
    const [name, grade, title, band] = values;
    const expected = grade === '优秀' ? '[90,100]' : grade === '良好' ? '[75,90)' : '';
    if (!expected || band !== expected) return false;
    const {teacher, course, root} = identity();
    if (teacher !== name || course !== title || !compact(part(root, 'TaskMainContent_liveScore-')).endsWith(band)) return false;
    const buttons = all(tip, 'button,a,[role=button]').filter(b => compact(b));
    if (buttons.length !== 1 || buttons[0].matches('a[href]') ||
        !/^我知道了(?:[（(]?\d+[秒s][）)]?)?$/.test(compact(buttons[0]))) return false;
    const button = buttons[0], nav = teachingRubricNavigation();
    if (nav.tip === button || !enabled(button) || compact(button) !== '我知道了') return true;
    const r = button.getBoundingClientRect();
    if (!button.contains(document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2))) return true;
    nav.tip = button;
    button.click();
    return true;
  }
  // 回执只证明当前提交成功；下一门/下一位由独立的 advance 调用处理。
  function receipt() {
    const layers = dialogs();
    const success = /^(?:已?提交成功|答题成功)[！!。]?$/;
    const marked = parts(document, 'TaskMainContent_success_msg-').filter(n => success.test(compact(n)));
    const messages = marked.length ? marked : innermost(layers.length
      ? all(layers[0], 'p,span,div,h2,h3').filter(n => success.test(compact(n))) : []);
    if (messages.length !== 1) return null;
    const message = messages[0];
    if (!layers.every(d => d.contains(message))) return null;
    const panel = innermost(layers)[0] || message.parentElement;
    if (!panel || panel === document.body || panel.querySelector('input,textarea,select,iframe,form') ||
        /失败|错误|重试|撤销|删除|重新登录|重新提交|授权|验证码/.test(compact(panel))) return null;
    // 右上角关闭图标与正文切课控件并存。优先唯一的切课操作，不能误点关闭。
    const actions = all(panel, 'button,a,[role=button],span,div');
    const pick = pattern => controls(actions.filter(n => pattern.test(compact(n))));
    let next = pick(/^(下一位教师|下一门课程)$/);
    if (!next.length) next = pick(/^(返回我的问卷|返回问卷列表|返回列表|查看结果|完成|我知道了|确定)$/);
    if (!next.length) next = innermost([...new Set([...pick(/^(关闭|×)$/),
      ...all(panel, '[aria-label="Close"],[aria-label="关闭"],.ant-modal-close,img[class*="index_close_btn-"]')])]);
    if (next.length > 1 || next[0]?.closest('a[href],form')) return null;
    return {panel, next: next[0]};
  }
  function snapshot(confirmation = false) {
    route();
    const modals = reasons();
    const modal = modals[0];
    if (modals.length > 1 || !confirmation && dialogs().some(node =>
      !modal || !(modal.contains(node) || node.contains(modal)))) fail('blocked');
    const {root, course, teacher, pending} = identity();
    if (!pending) fail('blocked');
    const live = compact(part(root, 'TaskMainContent_liveScore-'));
    const band = /^(\d{1,3}(?:\.0+)?)分(\[90,100\]|\[75,90\))$/.exec(live);
    if (!band || Number(band[1]) > 100) fail('unsupported');
    const items = parts(root, 'index_subjectItem-');
    if (items.length < 8 || items.length > 21) fail('unsupported');
    const last = items.pop();
    const comment = only(parts(last, 'index_UEditoTextarea-')
      .filter(n => n.matches('textarea[placeholder="请输入您的回答"]')));
    const counter = compact(part(last, 'index_numCount-'));
    // 平台按问卷配置字数上限；识别 3000 字版不改变本机评语的 300 字上限。
    const length = /^输入字(\d{1,4})\/(300|3000)$/.exec(counter);
    const required = /(?:至少|不少于|最少|字数大于等于)(\d{1,3})(?:个)?字(?:以上)?(?:的)?(?:评价|意见|建议)/.exec(compact(root));
    const minComment = Math.max(comment.minLength, Number(required?.[1] || 1));
    const inputs = all(root, 'input,textarea,select,[contenteditable="true"]').filter(n => !modal?.contains(n));
    if (!length || Number(length[1]) > Number(length[2]) || inputs.length !== items.length + 1 ||
        parts(root, 'index_sliderBox-').length !== items.length) fail('unsupported');
    const fields = items.map(item => {
      const box = part(item, 'index_sliderBox-');
      const tips = all(part(box, 'index_silderTips-'), 'span').map(compact);
      if (tips.length !== 2 || tips[0] !== '0' || !['5', '10', '15'].includes(tips[1])) fail('unsupported');
      const max = Number(tips[1]);
      const input = only(all(box, 'input').filter(n => closestPart(n, 'index_sliderInput-', box)));
      if (!(input.type === 'number' || (input.type === 'text' && input.getAttribute('role') === 'spinbutton')) ||
          input.validity.badInput || [input.max, input.getAttribute('aria-valuemax')].some(v => v && Number(v) !== max) ||
          [input.min, input.getAttribute('aria-valuemin')].some(v => v && Number(v) !== 0)) fail('unsupported');
      const init = parts(box, 'index_initState-').length === 1;
      const echoes = [...parts(item, 'index_currentValue-'), ...parts(item, 'index_sliderToolTip-')].map(compact);
      if (parts(item, 'index_maxValue-').some(n => Number(compact(n)) !== max)) fail('unsupported');
      return {input, max, init, echoes};
    });
    const maxima = fields.map(f => f.max);
    if (maxima.reduce((a, b) => a + b) !== 100) fail('unsupported');
    let reason, minimum = 1;
    if (modal) {
      const title = compact(modal);
      if (!/您对该教师的评价较高[，,]请填写原因|需要填写评价(?:高分或低分)?原因/.test(title) ||
          /评价较低|不合格|验证码|授权|删除/.test(title) ||
          all(modal, 'input,textarea,select').length !== 1) fail('blocked');
      reason = one(modal, 'textarea[placeholder="请填写原因"]');
      minimum = Math.max(reason.minLength, Number(/字数大于等于(\d{1,3})字/.exec(title)?.[1] || 1));
      editable(reason);
    } else if (!confirmation) {
      editable(comment);
      fields.forEach(field => editable(field.input));
    }
    return {root, course, teacher, maxima, fields, comment, length: Number(length[1]),
      reason, minimum, minComment, total: Number(band[1]), excellent: band[2] === '[90,100]'};
  }
  const unavailable = node => node.matches(':disabled') || node.closest(
    '[inert],[disabled],[aria-disabled="true"],[aria-busy="true"],[class*="disabled" i],' +
    '.am-button-loading,.adm-button-loading,.ant-btn-loading');
  const enabled = node => !unavailable(node) && getComputedStyle(node).pointerEvents !== 'none';
  // antd-mobile 常给文案 span 设置 pointer-events:none。先去重，再回到同文案的可点父层；
  // 不能先过滤禁用项，否则可能改点禁用项外面的普通 div。
  function controls(matches) {
    return [...new Set(innermost(matches).map(node => {
      if (!unavailable(node) && getComputedStyle(node).pointerEvents === 'none') {
        for (let p = node.parentElement; p; p = p.parentElement) {
          if (matches.includes(p) && enabled(p)) return p;
        }
      }
      return node;
    }))];
  }
  function press(node) {
    node.scrollIntoView({block: 'nearest', inline: 'nearest', behavior: 'instant'});
    node.click();
  }
  return {snapshot, editable, route, dialogs, reasons, identity, all, compact, complete, auxiliary, parts,
    teacherTabs, activeTab, enabled, controls, innermost, listing, listVisible, listError, press, answerTip, receipt};
}

function readTeachingRubric() {
  'use strict';
  const ui = teachingRubricDocument();
  try {
    ui.route();
    if (ui.answerTip()) return {waiting: 'notice'};
    if (ui.receipt()) return {listing: true};
    const {course, teacher, maxima, excellent, minComment} = ui.snapshot();
    const navigation = teachingRubricNavigation();
    delete navigation.returning;
    delete navigation.observation;
    return {course, teacher, maxima, excellent, ...(minComment > 1 ? {minComment} : {})};
  } catch (_) {
    // 重进答卷时有些版本默认激活第一位已完成教师，原生层应走切换分支而非重填。
    try {
      ui.route();
      if (ui.dialogs().length || ui.reasons().length) return null;
      if (ui.listing() && !ui.parts(document, 'TaskMainContent_main-').length) {
        return {listing: true};
      }
      // 也可能默认停在「课程题」或助教标签，交给 advance 查找未完成的授课教师。
      if (!ui.identity().pending) return {listing: true};
    } catch (_) { /* 未辨认出明确的完成标签 */ }
    return null;
  }
}

// 平台数字框会把 9 格式化为 9.00，滑块和分项说明仍显示 9。
// 仅去掉全零小数部分，不舍入、不把空值当 0；评语、理由仍按原文核对。
function sameRubricScore(text, score) {
  return text.replace(/\.0+$/, '') === String(score);
}

async function applyTeachingRubric(plan, active, progress) {
  'use strict';
  const lock = Symbol.for('jizhicha.teaching.draft.inProgress');
  if (globalThis[lock]) return {status: 'blocked', count: 0};
  globalThis[lock] = true;
  let count = 0;
  const fail = status => { throw status; };
  const check = () => {
    if (typeof active !== 'function' || active() !== true) fail('interrupted');
  };
  try {
    check();
    const ui = teachingRubricDocument();
    const initial = ui.snapshot();
    const url = location.href;
    const {course, teacher, maxima, scores, score, fullScoreReason, comment} = plan || {};
    // ReasonSetting 可按阈值触发，并不只限 100 分。非满分仅沿用本门已确认的评价。
    const reasonText = score === 100 ? fullScoreReason : comment;
    if (course !== initial.course || teacher !== initial.teacher ||
        !Array.isArray(maxima) || !Array.isArray(scores) || maxima.length !== initial.fields.length ||
        scores.length !== maxima.length || initial.maxima.some((max, i) => max !== maxima[i])) fail('changed');
    if (![89, 99, 100].includes(score) || (score >= 90) !== initial.excellent ||
        initial.maxima.some((max, i) => !Number.isInteger(scores[i]) || scores[i] < 0 || scores[i] > max) ||
        scores.reduce((a, b) => a + b) !== score ||
        typeof comment !== 'string' || comment.trim().length < initial.minComment || comment.length > 300 ||
        typeof fullScoreReason !== 'string' || fullScoreReason.length > 300 ||
        (score === 100 ? fullScoreReason.trim().length < initial.minimum : fullScoreReason !== '') ||
        (initial.reason && reasonText.trim().length < initial.minimum)) fail('blocked');
    const inspect = (pending, key) => {
      check();
      const state = ui.snapshot();
      // 有的页面在填完评语时就弹出满分理由；只在整卷已回读后接纳该变化。
      const openedReason = !initial.reason && state.reason && count === scores.length &&
        state.total === score && state.comment.value === comment && reasonText.trim().length >= state.minimum;
      if (url !== location.href || initial.root !== state.root || state.course !== course ||
          state.teacher !== teacher || state.excellent !== initial.excellent ||
          (!openedReason && initial.reason !== state.reason) || initial.comment !== state.comment ||
          state.fields.length !== scores.length || state.fields.some((f, i) =>
            f.input !== initial.fields[i].input || f.max !== maxima[i])) fail('changed');
      // 全卷先检查一遍；后续每次写入前也检查，避免在其他题已冲突时部分改动。
      if (state.fields.some(({input, init, echoes}, i) => input.value === ''
          ? !init || i < count : !sameRubricScore(input.value, scores[i]) || (pending !== input && (init ||
            !echoes.length || echoes.some(text => !sameRubricScore(text, scores[i]))))) ||
          (state.comment.value !== '' && state.comment.value !== comment) ||
          (state.reason && state.reason.value !== '' && state.reason.value !== reasonText)) fail('changed');
      if (state.length !== state.comment.value.length && pending !== state.comment) fail('changed');
      if (pending) {
        const field = state.fields[key];
        if (field && (field.init || !field.echoes.length ||
            field.echoes.some(text => !sameRubricScore(text, scores[key])))) return null;
        if (pending === state.comment && state.length !== comment.length) return null;
        if (state.fields.every(f => f.input.value !== '') && state.total !== score) return null;
      }
      return state;
    };
    const fill = async (node, value, key) => {
      check();
      ui.editable(node);
      if (node.value !== '') fail('changed');
      const proto = node instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
      if (node._valueTracker && typeof node._valueTracker.setValue === 'function') node._valueTracker.setValue('');
      Object.getOwnPropertyDescriptor(proto, 'value').set.call(node, value);
      node.dispatchEvent(new Event('input', {bubbles: true}));
      node.dispatchEvent(new Event('change', {bubbles: true}));
      // 慢机可能需要几帧才回显。只等当前字段，不重发事件，也不放宽其余字段的检查。
      const until = Date.now() + 650;
      do {
        await new Promise(resolve => setTimeout(resolve, 40));
        check();
        if (key === undefined ? node.value !== value : !sameRubricScore(node.value, value)) fail('interrupted');
        const state = inspect(node, key);
        if (state) return state;
      } while (Date.now() < until);
      fail('changed');
    };
    let state = inspect();
    if (state.reason && (state.total !== score || state.comment.value !== comment ||
        state.fields.some(f => f.input.value === ''))) fail('changed');
    for (let i = 0; i < scores.length; i++) {
      check();
      const input = state.fields[i].input;
      if (input.value === '') {
        state = await fill(input, String(scores[i]), i);
      }
      if (state.fields[i].input.value === '') fail('changed');
      count++;
      if (typeof progress === 'function') progress(count, scores.length);
    }
    if (state.total !== score) fail('changed');
    if (state.comment.value === '') {
      state = await fill(state.comment, comment);
    }
    if (state.reason && state.reason.value === '') await fill(state.reason, reasonText);
    await new Promise(resolve => setTimeout(resolve, 75));
    state = inspect();
    if (state.total !== score || state.fields.some(f => f.input.value === '') || state.comment.value !== comment) {
      fail('interrupted');
    }
    return {status: score === 100 && !state.reason?.value ? 'reason_pending' : 'done', count};
  } catch (error) {
    if (error === 'challenge') return {status: 'blocked', count};
    return {status: ['changed', 'blocked', 'unsupported', 'interrupted'].includes(error) ? error : 'interrupted', count};
  } finally {
    delete globalThis[lock];
  }
}

// 网页的确认框可能用多层 div/a/span 包裹同一文案；只点最内层一次。
async function submitTeachingRubric(active, expected) {
  'use strict';
  const lock = Symbol.for('jizhicha.teaching.draft.inProgress');
  if (globalThis[lock]) return {status: 'blocked', detail: 'lock'};
  globalThis[lock] = true;
  try {
    const ui = teachingRubricDocument();
    const primary = /^(?:提交|提交评价|下一位|保存并下一位|完成|确定提交)$/;
    const confirmation = /^(?:确定|确认|确认提交)$/;
    function check() {
      ui.route();
      if (typeof active !== 'function' || active() !== true) throw 'interrupted';
    }
    function choices(dialogs, reason) {
      const popup = dialogs.length || reason;
      const matches = ui.all(document, 'button,a,[role="button"],div,span').filter(node => {
        if (dialogs.length ? !dialogs.every(d => d.contains(node)) : reason && !reason.contains(node)) return false;
        const text = ui.compact(node);
        return (popup && confirmation.test(text)) || ((!popup || reason) && primary.test(text));
      });
      return ui.controls(matches);
    }
    function modal() {
      const dialogs = ui.dialogs();
      const reasons = ui.reasons();
      const reason = reasons[0];
      // 两个弹窗的进退动画可能重叠。重叠期间不点击，也不提前让应用补填。
      if (reasons.length > 1 || reason && dialogs.some(d => !d.contains(reason) && !reason.contains(d))) {
        return {dialogs, reason};
      }
      // Flutter 只允许补填一次。等理由框的标题和输入区一起可用再交回，不消耗在入场动画上。
      const inputs = reason ? ui.all(reason, 'textarea[placeholder="请填写原因"]') : [];
      const input = inputs.length === 1 && ui.enabled(inputs[0]) && !inputs[0].readOnly &&
        (ui.parts(reason, 'index_reason_title_wrap-').length === 1 ||
          /需要填写评价原因/.test(ui.compact(reason))) ? inputs[0] : null;
      return {dialogs, reason, empty: input && !input.value.trim(), input};
    }
    check();
    const initial = ui.identity();
    if (!expected || initial.course !== expected.course || initial.teacher !== expected.teacher) return {status: 'page'};
    if (ui.complete(initial.tab)) return {status: 'submitted_current'};
    if (!initial.pending) return {status: 'page'};
    const start = modal();
    const {score, scores, maxima, comment, fullScoreReason} = expected;
    const reasonText = score === 100 ? fullScoreReason : comment;
    const verified = (confirmation = false) => {
      const state = ui.snapshot(confirmation);
      return initial.root === state.root && state.course === expected.course && state.teacher === expected.teacher &&
        [89, 99, 100].includes(score) && state.excellent === (score >= 90) && state.total === score &&
        Array.isArray(scores) && scores.length === state.fields.length &&
        Array.isArray(maxima) && maxima.length === state.fields.length &&
        scores.reduce((sum, n) => sum + n, 0) === score &&
        state.fields.every(({input, max, init, echoes}, i) => max === maxima[i] &&
          Number.isInteger(scores[i]) && scores[i] >= 0 && scores[i] <= max &&
          !init && sameRubricScore(input.value, scores[i]) &&
          echoes.length && echoes.every(text => sameRubricScore(text, scores[i]))) &&
        typeof comment === 'string' && comment.trim().length >= state.minComment && comment.length <= 300 &&
        state.comment.value === comment && state.length === comment.length &&
        typeof fullScoreReason === 'string' && (score === 100 ? fullScoreReason.trim() : fullScoreReason === '') &&
        (!state.reason || reasonText.trim().length >= state.minimum && state.reason.value === reasonText);
    };
    if (start.empty) return {status: 'reason_pending'};
    // 补完满分理由后的第二次调用只能点击该弹窗，不能再点下层的提交。
    if ((start.dialogs.length || start.reason) && !start.input) throw 'dialog';
    if (!verified()) throw 'changed';
    const buttons = choices(start.dialogs, start.reason);
    if (!buttons.length) return {status: 'missing'};
    const enabled = buttons.filter(ui.enabled);
    if (enabled.length > 1) throw 'ambiguous';
    const button = enabled[0];
    if (!button) return {status: 'disabled'};
    const sent = Symbol.for('jizhicha.teaching.rubric.sent');
    const previous = globalThis[sent];
    const url = location.href;
    const reasonStep = !!start.reason;
    if (previous?.url === url && previous.course === initial.course && previous.teacher === initial.teacher &&
        (!reasonStep || previous.reasonStep)) throw 'already_sent';
    check();
    globalThis[sent] = {url, course: initial.course, teacher: initial.teacher, reasonStep};
    // 同 URL 切换教师时弹窗容器可能复用；仅新答卷通过提交前校验后解除上一次切课锁。
    if (!reasonStep) delete teachingRubricNavigation().receipt;
    ui.press(button);
    const startTime = Date.now();
    let deadline = startTime + 4200;
    const confirmed = new Set();
    while (true) {
      check();
      if (location.href !== url) {
        // 只有问卷列表能确认全部完成。切页只能触发下一轮读取，未知页面不报成功。
        return {status: ui.listing() ? 'next' : 'page'};
      }
      if (ui.receipt()) return {status: 'submitted_current'};
      const {dialogs, reason, empty} = modal();
      if (empty && !reasonStep) return {status: 'reason_pending'};
      if (dialogs.length || reason) {
        const explanation = ui.parts(document, 'index_ConfirmText-').some(n => /^提交说明/.test(ui.compact(n)));
        if (explanation && !confirmed.has('explanation')) deadline = startTime + 16000;
        if (Date.now() >= deadline) throw 'dialog';
        const kind = explanation ? 'explanation' : 'score';
        if (!confirmed.has(kind) && !reason) {
          const controls = choices(dialogs).filter(ui.enabled);
          if (controls.length > 1) throw 'dialog';
          if (controls.length) {
            check();
            const text = ui.compact(dialogs[0]);
            const displayed = /(?:评分为|当前问卷分数)(\d+(?:\.0+)?)分/.exec(text);
            if ((!/提交|请确认是否要评价下一位教师/.test(text) && !/^取消(?:确定|确认)$/.test(text)) ||
                (displayed && Number(displayed[1]) !== score) ||
                controls[0].closest('a[href],form') ||
                /失败|错误|重试|撤销|删除|放弃|退出|未填写|重新登录|验证码|授权/.test(text)) throw 'dialog';
            if (!verified(true)) throw 'changed';
            ui.press(controls[0]);
            confirmed.add(kind);
            deadline = Math.min(startTime + 20000, Date.now() + 4200);
          }
        }
      } else {
        // React 切页时可能先卸载旧标签，再挂载新标签；不重放提交。
        let current;
        try { current = ui.identity(); } catch (_) {}
        if (current?.pending && (current.course !== initial.course || current.teacher !== initial.teacher)) {
          return {status: 'next'};
        }
        if (current && ui.complete(current.tab)) {
          // 平台先刷新完成图标，约 600ms 后才挂载「下一门课程」。
          teachingRubricNavigation().waitReceiptUntil = Date.now() + 800;
          return {status: 'submitted_current'};
        }
        if (!current && !initial.root.isConnected) {
          // details 路由内也会原地换组件。旧卷卸载且问卷列表已挂载，只证明已返回，不计作完成。
          const text = ui.compact(document.body);
          if (ui.listVisible(text) && !ui.listError(text)) return {status: 'returned'};
        }
        if (Date.now() >= deadline) throw 'timeout';
      }
      await new Promise(resolve => setTimeout(resolve, 80));
    }
  } catch (error) {
    if (error === 'unsupported') return {status: 'page'};
    const detail = ['dialog', 'challenge', 'timeout', 'interrupted', 'changed', 'ambiguous', 'already_sent']
      .includes(error) ? error : 'interrupted';
    return {status: 'blocked', detail};
  } finally {
    delete globalThis[lock];
  }
}

// WebView 每次注入有独立作用域。把短暂的导航状态留在当前文档，避免在 SPA 卸载前重复点击。
function teachingRubricNavigation() {
  'use strict';
  const key = Symbol.for('jizhicha.teaching.rubric.navigation');
  if (globalThis[key]?.url !== location.href) {
    // 切进答卷后仍记住刚打开的卡片；返回列表时旧 DOM 可能先于新数据出现。
    globalThis[key] = {url: location.href, lastOpened: globalThis[key]?.lastOpened};
  }
  return globalThis[key];
}

function openPendingCourseFromList() {
  'use strict';
  const ui = teachingRubricDocument();
  ui.route();
  if (!ui.listing()) return {status: 'page'};
  if (ui.dialogs().length || ui.reasons().length) return {status: 'blocked', detail: 'dialog'};
  const state = teachingRubricNavigation();
  const wait = detail => ({status: 'wait', detail});
  const reset = detail => {
    delete state.observation;
    return wait(detail);
  };
  function stable(signature, delay) {
    const now = Date.now();
    if (state.observation?.signature !== signature || now < state.observation.since) {
      state.observation = {signature, since: now};
      return false;
    }
    return now - state.observation.since >= delay;
  }
  const text = ui.compact(document.body);
  const loading = ui.all(document, '[aria-busy="true"],[role="progressbar"],.am-activity-indicator,.adm-loading,' +
    '.ant-spin-spinning,[class*="skeleton" i]').length || /加载中|正在加载|正在获取/.test(text);
  if (loading || !ui.listVisible(text)) {
    return reset('list_loading');
  }
  if (ui.listError(text)) {
    delete state.observation;
    return {status: 'blocked', detail: 'list_changed'};
  }
  // 整页去空格会把标题末尾的年份或 0 拼进计数。只读同行数字，或同一个独立的计数容器。
  const lines = document.body.innerText.replace(/\u200b/g, '');
  const numbers = Array.from(lines.matchAll(/(\d+)[^\S\r\n]*未\s*完\s*成\s*评\s*价/g), m => Number(m[1]));
  if (!numbers.length) {
    const grouped = ui.all(document, 'p,li,div,section,span,label,button,a')
      .filter(node => /^\d+未完成评价$/.test(ui.compact(node)));
    for (const node of ui.innermost(grouped)) numbers.push(parseInt(ui.compact(node), 10));
  }
  if (numbers.length > 1 || numbers.some(n => !Number.isSafeInteger(n) || n > 999) ||
      /[?？-]未完成评价/.test(text)) {
    return reset('list_count');
  }
  const count = numbers[0];
  const nodes = ui.all(document, 'div,li,section,article,a,button,[role="button"]');
  const candidates = nodes.filter(node => {
    const label = ui.compact(node);
    return !label.includes('未完成评价') && label.split('授课教师').length === 2 &&
      label.split('进行中').length === 2;
  });
  // 先取最内层再排除禁用项，否则外层包装会代替已禁用的子卡片被点击。
  const cards = ui.innermost(candidates).filter(node => {
    const row = node.closest('li,article,a,button,[role="button"]') || node;
    if (row.closest('[inert],form') || !ui.enabled(row) || !ui.enabled(node) ||
        /已完成|已答|已提交|已评价|已截止|已结束|未开始|已过期|未开放|暂停|非进行中|不在进行中|未进行中|删除|提交|确认/.test(ui.compact(row))) return false;
    const link = node.closest('a[href]');
    if (link && (link.origin !== location.origin || link.pathname !== location.pathname ||
        !/^#\/my-task\/(?:answer-final-evaluate\/?(?:\?|$)|details\/)/i.test(link.hash))) return false;
    return !node.matches('button[type="submit"]') && !node.querySelector('input,select,textarea,form');
  });
  if (count === 0) {
    if (cards.length || text.includes('进行中')) return reset('list_changed');
    // 初始 0 可能持续数秒。除了稳定计数，还必须有已完成卡片、明确空态或一致的非零总计。
    const done = Array.from(text.matchAll(/(\d+)已完成评价/g), m => Number(m[1]));
    const totals = Array.from(text.matchAll(/(?:共计?|总计|合计)(\d+)(?:门|份|项|个)(?:课程|评价|问卷)?/g),
      m => Number(m[1]));
    const totalMatches = totals.length === 1 && done.length === 1 &&
      totals[0] > 0 && totals[0] <= 999 && totals[0] === done[0];
    if (done.length > 1 || totals.length > 1 || (totals.length && done.length && !totalMatches)) {
      return reset('list_changed');
    }
    const completed = nodes.some(node => {
      const label = ui.compact(node);
      return !label.includes('未完成评价') && label.split('授课教师').length === 2 &&
        /已完成|已提交|已评价|已答卷/.test(label);
    });
    // 末门自动回列表时，未完成分页只剩页脚。已完成分页也有同名页脚，不能混用。
    const exhausted = ui.all(document, '[class*="_UnFinished_pullScroll-"]').some(list =>
      !ui.compact(list).includes('授课教师') &&
      ui.all(list, 'p[class*="_noMore-"]').some(n => ui.compact(n) === '没有更多数据了'));
    const empty = exhausted || /暂无待评(?:价)?(?:课程|问卷)|暂无未完成(?:的)?评价|全部(?:课程)?评价已完成|已完成全部评价|暂无待答问卷/.test(text);
    if (!totalMatches && !completed && !empty) return reset('list_zero');
    if (!stable(JSON.stringify(['zero', done, totals, completed, empty]), 1200)) return wait('list_zero');
    return {status: 'all_done'};
  }
  // 部分版本先挂卡片、后挂数字。缺数字只允许打开已稳定的待评卡片，绝不能推断清零。
  if (count !== undefined && cards.length > count) return reset('list_changed');
  if (!cards.length) return reset('list_loading');
  const keys = cards.map(node => {
    const row = node.closest('li,article,a,button,[role="button"]') || node;
    return [ui.compact(row), row.getAttribute('href') || ''];
  });
  const first = JSON.stringify([location.href, keys[0]]);
  if (state.lastOpened === first) return reset('list_opening');
  if (!stable(JSON.stringify(['rows', count, keys]), 300)) return wait('list_stabilizing');
  state.lastOpened = first;
  delete state.observation;
  ui.press(cards[0]);
  return {status: 'advanced'};
}

function advanceTeachingRubric() {
  'use strict';
  try {
    const ui = teachingRubricDocument();
    ui.route();
    if (globalThis[Symbol.for('jizhicha.teaching.draft.inProgress')]) return {status: 'blocked', detail: 'lock'};
    const state = teachingRubricNavigation();
    if (ui.answerTip()) return {status: 'stay'};
    const receipt = ui.receipt();
    if (receipt) {
      if (!receipt.next) return {status: 'course_done'};
      if (!ui.enabled(receipt.next) || state.receipt === receipt.panel) return {status: 'wait', detail: 'tab_opening'};
      state.receipt = receipt.panel;
      ui.press(receipt.next);
      return {status: 'advanced'};
    }
    // am-modal-wrap 先可见，正文和下一门仍在淡入。已提交的短等待窗口必须先于陌生弹窗判定。
    const dialog = ui.dialogs().length || ui.reasons().length;
    if (!ui.listing() && Date.now() < state.waitReceiptUntil + (dialog ? 800 : 0)) {
      return {status: 'wait', detail: 'tabs_loading'};
    }
    if (dialog) return {status: 'blocked', detail: 'dialog'};
    const roots = ui.parts(document, 'TaskMainContent_main-');
    if (!roots.length && ui.listing()) return openPendingCourseFromList();
    if (roots.length !== 1 || ui.parts(document, 'TaskMainContent_subTab-').length !== 1) {
      return {status: 'wait', detail: 'tabs_loading'};
    }
    const tabs = ui.teacherTabs();
    const teachers = tabs.filter(tab => !ui.auxiliary(ui.compact(tab.querySelector('p') || tab)));
    if (!teachers.length || tabs.filter(ui.activeTab).length !== 1) return {status: 'wait', detail: 'tabs_loading'};
    const pending = teachers.filter(tab => !ui.complete(tab));
    if (pending.some(ui.activeTab)) return {status: 'stay'};
    if (!pending.length) {
      const back = ui.controls(ui.all(document, 'button,a,[role="button"],div,span')
        .filter(node => /^(?:返回我的问卷|返回问卷列表)$/.test(ui.compact(node)))).filter(node => {
          const link = node.closest('a[href]') || node.querySelector('a[href]');
          return ui.enabled(node) && !node.closest('form') && (!link ||
            link.origin === location.origin && link.pathname === location.pathname &&
            /^#\/my-task\/details\//i.test(link.hash));
        });
      if (back.length !== 1) return {status: 'course_done'};
      if (state.returning) return {status: 'wait', detail: 'list_opening'};
      state.returning = true;
      ui.press(back[0]);
      return {status: 'advanced'};
    }
    const next = pending.find(ui.enabled);
    if (!next) return {status: 'wait', detail: 'tabs_disabled'};
    const change = JSON.stringify([ui.parts(document, 'TaskMainContent_course_name_inner-').map(ui.compact),
      ui.compact(tabs.find(ui.activeTab)), ui.compact(next)]);
    if (state.change === change) return {status: 'wait', detail: 'tab_opening'};
    state.change = change;
    ui.press(next);
    return {status: 'advanced'};
  } catch (error) {
    if (error === 'challenge') return {status: 'blocked', detail: 'challenge'};
    return {status: 'page'};
  }
}
