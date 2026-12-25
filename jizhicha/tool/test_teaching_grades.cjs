'use strict';

const assert = require('node:assert/strict');
const {existsSync, readFileSync} = require('node:fs');
const {join} = require('node:path');
const {test} = require('node:test');
const {runInNewContext} = require('node:vm');

const source = readFileSync(join(__dirname, '../android/app/src/main/assets/teaching_grades.js'), 'utf8');
const plain = data => JSON.parse(JSON.stringify(data));
const css = name => 'FinalSetScoreLevel_' + name;
const selected = css('listButtonChecked-2q4Dp');
const locked = css('listButtonDisabled-3fSbv');
const noticeText = '您好，感谢您参加本次学生评价。您的回答将成为改进教学的重要依据，' +
  '题目选项无对错之分，请根据自己的切身感受如实填答。您的个人信息将得到严格保密，谢谢您的支持。';
const plan = {excellent: 1, rows: [
  {course: '课程甲', teacher: '教师一', grade: '优秀'},
  {course: '课程甲', teacher: '教师二', grade: '良好'},
  {course: '课程乙', teacher: '教师一', grade: '良好'},
]};

// 手写页面只提供公开 DOM；无站点脚本、网络、账号、框架或原生接口。
class Element {
  constructor(tagName, cls = '', text = '') {
    this.tagName = tagName.toUpperCase();
    this.classes = new Set(cls.split(' '));
    this.classList = {contains: name => this.classes.has(name), [Symbol.iterator]: () => this.classes.values()};
    this.value = text;
    this.style = {};
    this.children = [];
    this.attrs = {};
  }
  add(...children) {
    for (const child of children) {
      child.parentElement = this;
      this.children.push(child);
    }
    return this;
  }
  get isConnected() { return this.tagName === 'BODY' || !!this.parentElement?.isConnected; }
  get innerText() { return this.value + this.children.map(child => child.innerText).join(''); }
  getAttribute(key) { return this.attrs[key] ?? null; }
  matches(selector) {
    return selector.split(',').some(s => {
      if (s.startsWith('.')) return this.classes.has(s.slice(1));
      const part = /^\[class\*="([^"]+)"\]$/.exec(s);
      if (part) return [...this.classes].some(c => c.includes(part[1]));
      if (s === '[class*="captcha" i]') return [...this.classes].some(c => /captcha/i.test(c));
      if (s === '[id*="captcha" i]') return /captcha/i.test(this.attrs.id || '');
      const attr = /^(\w*)\[([\w-]+)(?:="([^"]+)")?\]$/.exec(s);
      if (attr) return (!attr[1] || attr[1].toUpperCase() === this.tagName) &&
        attr[2] in this.attrs && (!attr[3] || attr[3] === this.attrs[attr[2]]);
      return s.toUpperCase() === this.tagName;
    });
  }
  querySelectorAll(selector) {
    return this.children.flatMap(child => [
      ...(child.matches(selector) ? [child] : []), ...child.querySelectorAll(selector),
    ]);
  }
  closest(selector) { return this.matches(selector) ? this : this.parentElement?.closest(selector); }
  contains(node) { return !!node && (node === this || this.contains(node.parentElement)); }
  getClientRects() { return this.isConnected ? [{}] : []; }
  getBoundingClientRect() { return {width: 20, height: 10, left: 0, top: this.y ?? 0}; }
  scrollIntoView(options) { this.scrolled = true; this.scrollOptions = plain(options); }
  click() {
    for (let p = this; p; p = p.parentElement) if (p.action) return p.action();
    throw new Error('unexpected click');
  }
}
const div = (name, text) => new Element('div', name ? css(name) : '', text);
function setup(roster = plan) {
  const hash = '#/my-task-score-level/final/task/term/0';
  const origin = 'https://jpv2-2.mycospxk.com';
  const pathname = '/wx/ver4.5.0/index.html';
  const location = {origin, pathname, hash, href: origin + pathname + hash};
  const body = new Element('body');
  const root = div();
  const counts = div('countInfo-3eLSf');
  const header = new Element('header', '', `您本次需要评价${roster.rows.length}位教师课程，各评价等级可选择人数为：`).add(counts);
  const description = div('', '请先选择教师课程等级再答卷，其中优秀 90-100分，良好 75-90分');
  const clicks = [];
  const forbidden = text => {
    const button = new Element('button', 'ant-btn', text);
    button.action = () => clicks.push('禁止点击：' + text);
    return button;
  };
  const submit = forbidden('确认并提交');
  submit.y = (roster.rows.length + 1) * 20;
  const optionsTop = submit.y + 20;
  const state = {body, root, location, counts, header, description, submit, clicks, active: true};
  function coverWith(node) {
    body.add(node);
    node.querySelectorAll('button').forEach((button, i) => { button.y = 200 + i * 20; });
    state.cover = node;
  }
  const rows = roster.rows.map(({course, teacher}, i) => {
    const name = div('rowCourseName-20vN-', course);
    const who = div('rowCourseTeacherName-1BABd', teacher);
    const button = div('listButton-1pfOK', '选择');
    button.y = i * 20;
    button.action = () => {
      clicks.push('选择' + i);
      if (!state.preventOpen) show(i);
      state.afterOpen?.(i);
    };
    const row = div('wrapClassName-3Vszq').add(div('circleIcon-2Wfqu'), div().add(name, who), div().add(button));
    return {name, who, button, row};
  });
  function select(i, grade) {
    const button = rows[i].button;
    button.value = grade || '选择';
    if (grade) button.classes.add(selected); else button.classes.delete(selected);
    const chosen = text => rows.filter(r => r.button.value.startsWith(text)).length;
    counts.value = (roster.excellent - chosen('优秀')) + ' 优秀 ' +
      (rows.length - roster.excellent - chosen('良好')) + ' 良好或合格或不合格';
  }
  function show(i) {
    const panel = div('modalWrap-1Zf4H');
    panel.classes.add('am-modal-wrap');
    panel.attrs.role = 'dialog';
    const subject = div('courseName-Fnzgx', rows[i].name.value);
    const instructor = div('courseTeacherName-mWULs', rows[i].who.value);
    const title = div('modalHeader-2aB-v', '选择评价等级');
    const options = ['优秀', '良好', '合格', '不合格'].map((grade, j) => {
      const option = div('modalButton--9QdW', grade);
      option.y = optionsTop + 20 * j;
      const cell = div().add(option);
      cell.action = () => {
        clicks.push(grade + i);
        if (!state.preventSelect) select(i, grade);
        if (!state.preventClose) panel.hidden = true;
        state.afterSelect?.(i);
      };
      return cell;
    });
    const target = div().add(subject, instructor);
    const content = new Element('div', 'am-modal-content');
    const modal = new Element('div', 'am-modal');
    modal.attrs.role = 'document';
    panel.add(modal.add(content.add(new Element('div', 'am-modal-body').add(title, target, div().add(...options)))));
    body.add(panel);
    Object.assign(state, {panel, subject, instructor, title, options: options.map(o => o.children[0])});
  }
  select(0, '');
  root.add(header, description, div().add(...rows.map(r => r.row)), div().add(forbidden('取消'), submit));
  body.add(root);
  let now = 0;
  const document = {
    body, querySelectorAll: selector => body.querySelectorAll(selector),
    elementFromPoint: (x, y) => {
      if (state.cover) return state.cover.querySelectorAll('button')
        .find(b => y >= b.y && y < b.y + 10) ||
        state.cover.querySelectorAll('a,div,span').find(b => b.action && b.innerText.includes('知道了')) || state.cover;
      if (y >= submit.y && y < submit.y + 10) return submit.offscreen && !submit.scrolled ? null : submit;
      const node = y >= optionsTop ? state.options[Math.floor((y - optionsTop) / 20)] : rows[Math.floor(y / 20)].button;
      if (state.floating && x <= 15) return state.floating;
      return state.obstructed || node.offscreen && !node.scrolled ? submit : node;
    },
  };
  const api = runInNewContext('(() => {\n' + source + '\nreturn {readGradeRows, applyTeachingGrades, confirmTeachingGrades};})()', {
    location, document, URL, innerWidth: 320, innerHeight: 600,
    getComputedStyle: node => node.style, Date: {now: () => now},
    setTimeout: (callback, ms) => { now += ms; state.tick?.(); queueMicrotask(callback); },
  });
  return Object.assign(state, {rows, select, show, forbidden, coverWith, document,
    advanceTime: ms => { now += ms; },
    read: advance => plain(api.readGradeRows(advance)),
    confirm: async () => plain(await api.confirmTeachingGrades(() => state.active)),
    run: async (input = roster, progress) =>
      plain(await api.applyTeachingGrades(input, () => state.active, progress)),
  });
}

test('读取页面剩余名额，按教师课程匹配，反序计划只点每行的选择和目标等级', async () => {
  const page = setup();
  assert.deepEqual(page.read(), {
    total: 3, excellent: 1, state: 'editable', locked: false, confirmEnabled: true,
    rows: plan.rows.map(r => ({...r, grade: '', locked: false})),
  });
  page.rows[1].button.offscreen = true;
  const result = await page.run({...plan, rows: plan.rows.toReversed()});
  assert.deepEqual(result, {status: 'done', count: 3});
  assert.equal(page.rows[1].button.scrolled, true);
  assert.deepEqual(page.clicks, ['选择0', '优秀0', '选择1', '良好1', '选择2', '良好2']);
  assert.deepEqual(page.read(), {
    total: 3, excellent: 1, state: 'filled', locked: false, confirmEnabled: true,
    rows: plan.rows.map(r => ({...r, locked: false})),
  });
  assert.deepEqual(await page.run(), result);
  assert.equal(page.clicks.length, 6);
});

test('等级、选择和弹层选项带表情或图标时保留已选行，只补齐空行', async () => {
  const page = setup();
  page.select(0, '优秀 😀');
  page.select(2, '良好\u200d👍🏻');
  page.rows[1].button.value = '选\u200b择 ▾ icon-down';
  page.afterOpen = () => page.options.forEach(option => option.value += ' ☺️');
  page.afterSelect = i => page.rows[i].button.value += ' \ue001';
  const roster = page.read();
  assert.equal(roster.excellent, 1);
  assert.deepEqual(roster.rows.map(r => r.grade), ['优秀', '', '良好']);
  assert.deepEqual(await page.run(), {status: 'done', count: 3});
  assert.deepEqual(page.clicks, ['选择1', '良好1']);
  assert.deepEqual(page.read().rows.map(r => r.grade), ['优秀', '良好', '良好']);
});

test('换版后按独立类名前缀识别名单、锁定标记和选级弹层，不接受子串冒充', async () => {
  const p = setup();
  function rebuild(root) {
    for (const node of [root, ...root.querySelectorAll('div')]) {
      node.classes = new Set(['fixture', ...[...node.classes].map(name =>
        name.startsWith(css('')) ? name.replace(/-.*$/, '-new') : name)]);
    }
  }
  p.select(0, '优秀');
  p.rows[0].button.classes.add(locked);
  rebuild(p.root);
  p.body.add(new Element('div', 'other-' + css('listButton-new')));
  p.afterOpen = () => rebuild(p.panel);
  assert.equal(p.read().state, 'partial_locked');
  assert.deepEqual(await p.run(), {status: 'done', count: 3});
  assert.deepEqual(p.clicks, ['选择1', '良好1', '选择2', '良好2']);
  p.counts.classes = new Set(['other-' + css('countInfo-new')]);
  assert.equal(p.read(), null);
});

test('19 行含优秀 😀，剩余 5 优秀 13 良好；浮钮、固定栏和非阻塞包装层不干扰选级', async () => {
  const rows = Array.from({length: 19}, (_, i) => ({
    course: '示例课程' + i, teacher: '示例教师' + i, grade: i < 6 ? '优秀' : '良好',
  }));
  const p = setup({excellent: 6, rows});
  p.select(0, '优秀 😀');
  p.submit.parentElement.style.position = 'fixed'; // 取消、确认并提交
  p.submit.parentElement.attrs.role = 'dialog';
  p.floating = p.forbidden('返回');
  p.floating.style.position = 'fixed';
  p.body.add(new Element('div', 'am-modal-wrap').add(p.floating), new Element('div', 'am-modal-wrap'));
  assert.equal(p.header.innerText, '您本次需要评价19位教师课程，各评价等级可选择人数为：5 优秀 13 良好或合格或不合格');
  const roster = p.read();
  assert.equal(roster.excellent, 6);
  assert.equal(roster.rows[0].grade, '优秀');

  // 读取名单之后出现的背景容器不在任何选级控件的命中路径上。
  const background = new Element('div', 'ant-modal-wrap', '占位');
  background.attrs.role = 'dialog';
  background.attrs['aria-modal'] = 'true';
  p.body.add(background);
  p.afterOpen = i => {
    const inner = p.panel.children[0];
    inner.attrs.role = 'dialog';
    inner.attrs['aria-modal'] = 'true';
    p.options.forEach(o => o.style.opacity = '0');
    if (i === 1) {
      // 首次打开仅遮罩接收命中，标题和选项在下一帧才可见。
      p.title.style.opacity = '0';
      p.cover = p.panel;
    }
  };
  p.tick = () => {
    if (!p.panel) return;
    p.cover = null;
    p.title.style.opacity = '1';
    p.options.forEach(o => o.style.opacity = '1');
  };
  const progress = [];
  assert.deepEqual(await p.run(undefined, n => progress.push(n)), {status: 'done', count: 19});
  assert.deepEqual(progress, rows.map((_, i) => i + 1));
  assert.deepEqual(p.clicks, rows.flatMap(({grade}, i) => i ? ['选择' + i, grade + i] : []));
  assert.deepEqual(p.read().rows.map(r => r.grade), rows.map(r => r.grade));
});

test('返回浮钮、无效遮罩、非阻塞弹层和隐藏验证组件不阻止滚动后选级', async () => {
  const p = setup();
  p.floating = p.forbidden('返回');
  p.floating.style.position = 'fixed';
  const transparent = new Element('div', 'am-modal-wrap', '占位');
  transparent.style.opacity = '0';
  const passive = new Element('div', 'ant-modal-wrap', '占位');
  passive.style.pointerEvents = 'none';
  const empty = new Element('div', 'am-modal-wrap');
  const zero = new Element('div', 'ant-modal-confirm', '占位');
  zero.getBoundingClientRect = () => ({width: 0, height: 0, top: 0, left: 0});
  const inactive = new Element('iframe');
  inactive.style.pointerEvents = 'none';
  const hidden = new Element('div', 'Captcha').add(new Element('input'));
  hidden.style.display = 'none';
  p.body.add(p.floating, transparent, passive, empty, zero, inactive, hidden,
    new Element('div', 'captcha-help', '占位'), new Element('iframe'),
    new Element('div', 'ant-modal-wrap').add(p.forbidden('占位')));
  p.afterOpen = () => { p.panel.children[0].attrs.role = 'dialog'; };
  assert.equal(p.read().state, 'editable');
  assert.deepEqual(await p.run(), {status: 'done', count: 3});
  const scroll = {block: 'center', inline: 'nearest', behavior: 'instant'};
  assert.deepEqual(p.rows[0].button.scrollOptions, scroll);
  assert.deepEqual(p.options[1].scrollOptions, scroll);
  assert.deepEqual(p.clicks, ['选择0', '优秀0', '选择1', '良好1', '选择2', '良好2']);
});

test('已选且全部锁定只读；同方案直接完成，冲突不点击', async () => {
  const page = setup();
  plan.rows.forEach((r, i) => page.select(i, r.grade));
  page.rows[0].button.classes.add(locked);
  page.rows[1].button.attrs.disabled = '';
  page.rows[2].button.attrs['aria-disabled'] = 'true';
  assert.deepEqual(page.read(), {
    total: 3, excellent: 1, state: 'locked', locked: true, confirmEnabled: false,
    rows: plan.rows.map(r => ({...r, locked: true})),
  });
  assert.deepEqual(await page.run(), {status: 'done', count: 3, detail: 'locked'});
  const rows = plan.rows.map((r, i) => ({...r, grade: i === 1 ? '优秀' : '良好'}));
  assert.deepEqual(await page.run({...plan, rows}), {status: 'changed', count: 0, detail: 'changed', reason: 'precheck'});
  assert.deepEqual(page.clicks, []);
});

test('确认并提交在选完前禁用不影响填写，填写本身不提交', async () => {
  const page = setup();
  page.submit.attrs.disabled = '';
  page.select(0, '优秀');
  page.afterSelect = i => { if (i === 2) delete page.submit.attrs.disabled; };
  assert.equal(page.read().confirmEnabled, false);
  assert.equal(page.read().state, 'editable');
  assert.deepEqual(await page.run(), {status: 'done', count: 3});
  assert.equal(page.read().state, 'filled');
  assert.deepEqual(page.clicks, ['选择1', '良好1', '选择2', '良好2']);
});

async function filledPage() {
  const p = setup();
  plan.rows.forEach(({grade}, i) => p.select(i, grade));
  p.submit.action = () => {
    p.clicks.push('确认并提交');
    p.afterSubmit?.();
  };
  assert.deepEqual(await p.run(), {status: 'done', count: 3});
  return p;
}

function leaveGrades(p) {
  p.location.hash = '#/my-task/details/fixture';
  p.location.href = p.location.origin + p.location.pathname + p.location.hash;
}

test('全部锁定时即使有残留遮罩也只回读，不触发弹窗或等待重试', async () => {
  const p = await filledPage();
  p.rows.forEach(r => r.button.classes.add(locked));
  p.counts.value = '1优秀2良好或合格或不合格'; // 只读页仍显示原名额。
  p.coverWith(new Element('div', 'ant-modal-wrap').add(p.forbidden('取消'), p.forbidden('确定')));
  p.tick = () => assert.fail('只读名单不需要轮询');
  assert.equal(p.read().state, 'locked');
  assert.equal(p.read().excellent, 1);
  assert.deepEqual(await p.run(), {status: 'done', count: 3, detail: 'locked'});
  assert.deepEqual(await p.confirm(), {status: 'blocked', detail: 'unverified', reason: 'before_submit'});
  assert.deepEqual(p.clicks, []);
});

test('补齐最后一行时平台直接锁定，残留遮罩不打断回读', async () => {
  const p = setup();
  p.select(0, '优秀');
  p.select(1, '良好');
  p.afterSelect = () => {
    p.rows.forEach(r => r.button.classes.add(locked));
    p.coverWith(new Element('div', 'ant-modal-wrap').add(p.forbidden('确认')));
  };
  assert.deepEqual(await p.run(), {status: 'done', count: 3, detail: 'locked'});
  assert.equal(p.read().state, 'locked');
  assert.deepEqual(p.clicks, ['选择2', '良好2']);
});

test('提交单独执行：滚动后只点一次，没有二次弹窗、直接跳转或锁定均不重试', async () => {
  for (const outcome of ['unchanged', 'left_grades', 'locked']) {
    const p = await filledPage();
    p.submit.offscreen = true;
    p.submit.value = '确认 并提交 ✔️';
    const hidden = p.forbidden('确认并提交');
    hidden.hidden = true;
    p.root.add(hidden);
    p.afterSubmit = () => {
      if (outcome === 'left_grades') leaveGrades(p);
      if (outcome === 'locked') p.rows.forEach(r => r.button.classes.add(locked));
    };
    assert.deepEqual(await p.confirm(), outcome === 'unchanged'
      ? {status: 'blocked', detail: 'unconfirmed', reason: 'after_submit'}
      : {status: outcome === 'left_grades' ? 'left_grades' : 'submitted'});
    assert.equal(p.submit.scrolled, true);
    assert.deepEqual(p.clicks, ['确认并提交']);
  }
});

test('提交后全行锁定与弹窗同时出现，锁定优先，不再确认', async () => {
  const p = await filledPage();
  p.afterSubmit = () => {
    p.rows.forEach(r => r.button.classes.add(locked));
    p.coverWith(new Element('div', 'am-modal-wrap').add(p.forbidden('确认')));
  };
  assert.deepEqual(await p.confirm(), {status: 'submitted'});
  assert.deepEqual(p.clicks, ['确认并提交']);
});

test('提交前后均忽略不遮挡控件的背景包装层，不误点其中的确认', async () => {
  const p = await filledPage();
  p.body.add(new Element('div', 'am-modal-wrap', '占位'));
  p.afterSubmit = () => p.body.add(new Element('div', 'ant-modal-wrap').add(p.forbidden('确认')));
  assert.deepEqual(await p.confirm(), {status: 'blocked', detail: 'unconfirmed', reason: 'after_submit'});
  assert.deepEqual(p.clicks, ['确认并提交']);
});

test('提交后等待网页二次弹窗，只点唯一明确的确认按钮一次并继续等跳转', async () => {
  for (const label of ['确定', '确认', '确认提交']) {
    const p = await filledPage();
    const ok = new Element('button', '', label);
    ok.action = () => p.clicks.push(label);
    const dialog = new Element('div', '', '确认提交评价等级？').add(p.forbidden('取消'), ok);
    dialog.attrs.role = 'dialog';
    p.afterSubmit = () => { p.submit.attrs.disabled = ''; };
    let ticks = 0;
    p.tick = () => {
      if (++ticks === 2) p.coverWith(new Element('div', 'am-modal-wrap').add(dialog));
      if (ticks === 5) leaveGrades(p);
    };
    assert.deepEqual(await p.confirm(), {status: 'left_grades'});
    assert.deepEqual(p.clicks, ['确认并提交', label]);
  }
});

test('网页二次确认支持多层 a/div/span，命中外层时仍只点最内层，跳过取消及加载中的按钮', async () => {
  for (const tag of ['button', 'a', 'div', 'span']) {
    const p = await filledPage();
    const label = new Element('span', '', '确认提交');
    label.style.pointerEvents = 'none';
    const button = new Element(tag, 'is-loading').add(div().add(new Element('strong').add(label)));
    label.action = () => { p.clicks.push('确认提交'); leaveGrades(p); };
    const dialog = new Element('div', 'am-modal-wrap', '评价等级提交后不可修改').add(p.forbidden('取消'), button);
    p.afterSubmit = () => {
      p.coverWith(dialog);
      p.document.elementFromPoint = () => button;
    };
    let ticks = 0;
    p.tick = () => { if (++ticks === 3) button.classes.delete('is-loading'); };
    assert.deepEqual(await p.confirm(), {status: 'left_grades'});
    assert.ok(ticks >= 3);
    assert.deepEqual(p.clicks, ['确认并提交', '确认提交']);
  }
});

test('滚动期间暂停不提交，恢复后并发调用也只提交一次', async () => {
  const p = await filledPage();
  p.submit.offscreen = true;
  p.tick = () => { p.active = false; };
  assert.deepEqual(await p.confirm(), {status: 'blocked', detail: 'interrupted', reason: 'before_submit'});
  assert.deepEqual(p.clicks, []);
  p.active = true;
  p.tick = null;
  await p.run();
  const first = p.confirm();
  assert.deepEqual(await p.confirm(), {status: 'blocked', detail: 'lock', reason: 'before_submit'});
  assert.deepEqual(await first, {status: 'blocked', detail: 'unconfirmed', reason: 'after_submit'});
  assert.deepEqual(p.clicks, ['确认并提交']);
});

test('名单不完整、提交按钮缺失或不唯一、已禁用或锁定、暂停、遮挡或错页均不点击', async () => {
  for (const [status, change, detail = status] of [
    ['incomplete', p => p.select(2, '')],
    ['incomplete', p => p.rows[0].button.value = ''],
    ['missing', p => p.submit.hidden = true],
    ['missing', p => p.root.add(p.forbidden('确认并提交'))],
    ['disabled', p => p.submit.attrs.disabled = ''],
    ['blocked', p => p.active = false, 'interrupted'],
    ['blocked', p => p.coverWith(new Element('div', 'ant-modal-wrap').add(p.forbidden('确认'))), 'dialog'],
    ['blocked', p => p.coverWith(new Element('div', 'captcha').add(new Element('input'))), 'challenge'],
    ['page', leaveGrades],
  ]) {
    const p = await filledPage();
    change(p);
    assert.deepEqual(await p.confirm(), {status, detail, reason: 'before_submit'});
    assert.deepEqual(p.clicks, []);
  }
});

test('网页二次弹窗操作不明确或提交后暂停，既不点弹窗也不重复提交', async () => {
  for (const [active, ...labels] of [[true, '确定', '确认'], [true, '我知道了'], [false, '确认']]) {
    const p = await filledPage();
    p.afterSubmit = () => {
      const dialog = new Element('div').add(...labels.map(p.forbidden));
      dialog.attrs.role = 'alertdialog';
      p.coverWith(dialog);
      p.active = active;
    };
    assert.deepEqual(await p.confirm(), {status: 'blocked', detail: active ? 'dialog' : 'interrupted', reason: 'after_submit'});
    assert.deepEqual(p.clicks, ['确认并提交']);
  }
});

test('二次确认后仍有弹窗时不误报提交成功，也不再次点击', async () => {
  const p = await filledPage();
  const ok = new Element('button', '', '确认');
  ok.action = () => p.clicks.push('确认');
  p.afterSubmit = () => p.coverWith(new Element('div', 'am-modal-wrap', '确认提交等级？').add(ok));
  assert.deepEqual(await p.confirm(), {status: 'blocked', detail: 'dialog', reason: 'after_submit'});
  assert.deepEqual(p.clicks, ['确认并提交', '确认']);
});

test('完整已选名单在确认暂不可用时不是已提交，不伪造锁定标记', async () => {
  for (const disable of [p => p.submit.hidden = true, p => p.submit.attrs.disabled = '']) {
    const page = setup();
    disable(page);
    page.select(0, '优秀');
    page.select(1, '良好');
    page.select(2, '良好');
    assert.deepEqual(page.read(), {
      total: 3, excellent: 1, state: 'filled', locked: false, confirmEnabled: false,
      rows: plan.rows.map(r => ({...r, locked: false})),
    });
    assert.deepEqual(await page.run(), {status: 'done', count: 3});
    assert.deepEqual(page.clicks, []);
  }
});

test('部分锁定时仅填写空白可选行，执行中锁定则停止', async () => {
  const page = setup();
  page.select(1, '良好');
  page.select(2, '良好');
  page.rows[2].button.classes.add(locked);
  assert.deepEqual(page.read(), {
    total: 3, excellent: 1, state: 'partial_locked', locked: false, confirmEnabled: true,
    rows: plan.rows.map((r, i) => ({...r, grade: i === 0 ? '' : r.grade, locked: i === 2})),
  });
  const rows = plan.rows.map((r, i) => ({...r, grade: i === 2 ? '优秀' : '良好'}));
  assert.deepEqual(await page.run({...plan, rows}), {status: 'changed', count: 0, detail: 'changed', reason: 'precheck'});
  assert.deepEqual(page.clicks, []);
  assert.deepEqual(await page.run(), {status: 'done', count: 3});
  assert.deepEqual(page.clicks, ['选择0', '优秀0']);
  assert.equal(page.read().state, 'filled');

  const changed = setup();
  changed.afterOpen = i => changed.rows[i].button.classes.add(locked);
  assert.deepEqual(await changed.run(), {status: 'changed', count: 0, detail: 'changed', reason: 'select_grade'});
  assert.deepEqual(changed.clicks, ['选择0']);
});

test('半填重试保留同方案已有的优秀与良好；冲突、锁定、配额变化不开始', async () => {
  const page = setup();
  page.select(1, '良好');
  page.select(0, '优秀');
  assert.equal(page.read().excellent, 1);
  assert.deepEqual(await page.run(), {status: 'done', count: 3});
  assert.deepEqual(page.clicks, ['选择2', '良好2']);
  for (const mutate of [
    p => p.select(2, '优秀'), p => p.rows[2].button.classes.add(locked),
    p => p.rows[2].button.classes.add(selected), p => p.rows[2].button.classes.delete(css('listButton-1pfOK')),
    p => p.rows[2].button.attrs['aria-disabled'] = 'true', p => p.rows[1].row.hidden = true,
    p => p.rows[1].who.value = '教师一', p => p.rows[2].who.value = '另一位',
    p => p.counts.value = '2优秀1良好或合格或不合格', p => p.header.value = '您已完成3位教师课程评价等级设置。',
    p => p.description.value = '请先选择教师课程等级再答卷，优秀85-100分，良好75-85分',
  ]) {
    const p = setup();
    mutate(p);
    assert.notEqual((await p.run()).status, 'done');
    assert.deepEqual(p.clicks, []);
  }
});

test('仅允许原站和完整等级页；拒绝错误按钮、隐藏页、提示和提交确认框', async () => {
  for (const mutate of [
    p => p.location.origin += '.invalid', p => p.location.pathname = '/wx/other/index.html',
    p => p.location.hash = '#/my-task-score-level/', p => p.location.hash = '#/survey',
    p => p.document.hidden = true, p => p.submit.value = '去答题', p => p.submit.hidden = true,
    p => p.root.add(p.forbidden('确认并提交')), p => p.show(0),
    p => p.coverWith(new Element('div', 'am-modal-wrap').add(p.forbidden('取消'), p.forbidden('确定'))),
    p => p.coverWith(new Element('iframe')),
    p => { const otp = new Element('input'); otp.attrs.autocomplete = 'one-time-code'; p.body.add(otp); },
  ]) {
    const p = setup();
    mutate(p);
    assert.equal(p.read(), null);
    assert.notEqual((await p.run()).status, 'done');
    assert.deepEqual(p.clicks, []);
  }
  for (const pathname of ['/wx/index.html', '/wx/ver5.12.1/index.html']) {
    const p = setup();
    p.location.pathname = pathname;
    assert.equal(p.read().total, 3);
  }
  {
    const p = setup();
    const ok = new Element('button');
    ok.value = '我知道了';
    ok.click = () => p.clicks.push('我知道了');
    const modal = new Element('div', 'ant-modal-wrap', '提示').add(ok);
    p.coverWith(modal);
    assert.deepEqual(p.read(), {waiting: 'notice'});
    assert.deepEqual(p.clicks, ['我知道了']);
  }
});

test('非标准短提示：倒计时、禁用或加载期间只等待，不要求命中嵌套文字自身', () => {
  for (const tag of ['button', 'a', 'div', 'span']) {
    const p = setup();
    const text = new Element('span', '', '我知道了（5秒）');
    text.style.pointerEvents = 'none';
    const button = new Element(tag).add(text);
    const modal = new Element('div', 'custom-overlay', '提示').add(div().add(button));
    button.action = () => { p.clicks.push('提示'); modal.hidden = true; p.cover = null; };
    p.coverWith(modal);
    text.y = button.y;
    p.header.hidden = true; // 倒计时比名单先挂载
    assert.deepEqual(p.read(), {waiting: 'notice'});
    text.value = '我知道了';
    button.attrs['aria-disabled'] = 'true';
    assert.deepEqual(p.read(), {waiting: 'notice'});
    delete button.attrs['aria-disabled'];
    button.disabled = true;
    assert.deepEqual(p.read(), {waiting: 'notice'});
    button.disabled = false;
    for (const cls of ['is-disabled', 'is-loading']) {
      button.classes.add(cls);
      assert.deepEqual(p.read(), {waiting: 'notice'});
      button.classes.delete(cls);
    }
    assert.deepEqual(p.clicks, []);
    p.header.hidden = false;
    assert.deepEqual(p.read(), {waiting: 'notice'});
    assert.deepEqual(p.clicks, ['提示']);
    assert.equal(p.read().state, 'editable');
  }
});

test('执行前等待约五秒的说明框只关闭一次，淡出后仅填写未选行', async () => {
  const p = setup();
  p.select(0, '优秀');
  p.rows[0].button.classes.add(locked);
  const button = new Element('a', 'loading').add(new Element('span', '', '我知道了'));
  const modal = div('', '提示').add(button);
  p.coverWith(modal);
  let ticks = 0;
  button.action = () => p.clicks.push('提示');
  p.tick = () => {
    if (++ticks === 20) button.classes.delete('loading');
    if (ticks === 23) { modal.hidden = true; p.cover = null; }
  };
  assert.deepEqual(await p.run(), {status: 'done', count: 3});
  assert.deepEqual(p.clicks, ['提示', '选择1', '良好1', '选择2', '良好2']);
});

test('执行前说明框等待超过 9 秒，倒计时、aria-busy 与加载结束后再点', async () => {
  const p = setup();
  const button = new Element('button', '', '12 秒后我知道了');
  const dialog = new Element('div', 'am-modal-wrap', '提示' + noticeText).add(button);
  button.attrs['aria-busy'] = 'true';
  let ticks = 0;
  button.action = () => { p.clicks.push(ticks); dialog.hidden = true; p.cover = null; };
  p.coverWith(dialog);
  p.tick = () => {
    if (++ticks === 48) button.value = '我知道了';
    if (ticks === 51) delete button.attrs['aria-busy'];
  };
  assert.deepEqual(await p.run(), {status: 'done', count: 3});
  assert.equal(p.clicks[0], 51);
});

test('等级确认前后迟到的 12 秒说明框均可恢复；暂停或名单变化不发出新的提交', async () => {
  for (const phase of ['before', 'after', 'pause', 'changed']) {
    const p = await filledPage();
    const button = new Element('button', '', '我知道了（12 秒）');
    const dialog = new Element('div', 'am-modal-wrap', '提示' + noticeText).add(button);
    button.action = () => {
      p.clicks.push('阅读');
      dialog.hidden = true;
      p.cover = null;
      if (phase === 'changed') p.rows[1].who.value = '已换人';
    };
    if (phase !== 'after') p.coverWith(dialog);
    p.afterSubmit = () => {
      const go = complete(p).button;
      if (phase === 'after') {
        p.coverWith(dialog);
        p.document.elementFromPoint = () => dialog.hidden ? go : button;
      }
    };
    let ticks = 0;
    p.tick = () => {
      if (phase === 'pause') p.active = false;
      if (++ticks === 48) button.value = '我知道了';
    };
    const result = await p.confirm();
    if (phase === 'pause') {
      assert.equal(result.detail, 'interrupted');
      assert.deepEqual(p.clicks, []);
    } else if (phase === 'changed') {
      assert.equal(result.status, 'page');
      assert.deepEqual(p.clicks, ['阅读']);
    } else {
      assert.equal(result.status, 'submitted');
      assert.deepEqual(p.clicks, phase === 'before' ? ['阅读', '确认并提交'] : ['确认并提交', '阅读']);
    }
  }
});

test('选级中迟到的倒计时提示不误判为确认弹窗，等待后继续且不重复开面板', async () => {
  const p = setup();
  const button = new Element('span', 'loading', '我知道了');
  const modal = new Element('div', 'am-modal-wrap', '提示').add(button);
  p.afterOpen = i => { if (i === 0) p.coverWith(modal); };
  button.action = () => { p.clicks.push('提示'); modal.hidden = true; p.cover = null; };
  let ticks = 0;
  p.tick = () => { if (++ticks === 20) button.classes.delete('loading'); };
  assert.deepEqual(await p.run(), {status: 'done', count: 3});
  assert.deepEqual(p.clicks, ['选择0', '提示', '优秀0', '选择1', '良好1', '选择2', '良好2']);
});

test('提示框内的文字未淡入不能改点外层，整个弹窗隐藏后不再等待', () => {
  const p = setup();
  const text = new Element('span', '', '我知道了');
  const button = p.forbidden('').add(text);
  const modal = new Element('div', 'am-modal-wrap', '提示').add(button);
  text.style.opacity = '0';
  p.coverWith(modal);
  assert.deepEqual(p.read(), {waiting: 'notice'});
  assert.deepEqual(p.clicks, []);
  modal.hidden = true;
  p.cover = null;
  assert.equal(p.read().state, 'editable');
});

test('倒计时一直不结束则有界停止；含取消或验证内容的弹窗不作说明框处理', async () => {
  for (const title of ['提示', '取消', '安全验证']) {
    const p = setup();
    const modal = new Element('div', 'ant-modal-wrap', title).add(p.forbidden(
      title === '提示' ? '我知道了（5s）' : '我知道了'));
    p.coverWith(modal);
    assert.deepEqual(p.read(), title === '提示' ? {waiting: 'notice'} : null);
    const result = await p.run();
    assert.equal(result.detail, title === '提示' ? 'timeout' : 'dialog');
    assert.equal(result.reason, 'precheck');
    assert.deepEqual(p.clicks, []);
  }
});

test('真正的验证浮层、弹窗与名额耗尽才报告 blocked，移除障碍后可再次运行', async () => {
  for (const [detail, cover] of [
    ['challenge', new Element('div', 'captcha').add(new Element('input'))],
    ['challenge', new Element('iframe')],
    ['dialog', new Element('div', 'ant-modal-wrap', '占位')],
  ]) {
    const p = setup();
    p.coverWith(cover);
    assert.equal(p.read(), null);
    assert.deepEqual(await p.run(), {status: 'blocked', count: 0, detail, reason: 'precheck'});
    assert.deepEqual(p.clicks, []);
    cover.hidden = true;
    p.cover = null;
    assert.deepEqual(await p.run(), {status: 'done', count: 3});
  }
  const p = setup();
  p.afterOpen = () => {
    p.counts.value = '0 优秀 3 良好或合格或不合格';
    p.options[0].classes.add(css('disabled-4vGcK'));
  };
  assert.deepEqual(await p.run(), {status: 'blocked', count: 0, detail: 'quota', reason: 'select_grade'});
  assert.deepEqual(p.clicks, ['选择0']);
});

test('仍有名额时等待临时禁用解除；持续禁用不点击，也不误报名额耗尽', async () => {
  for (const temporary of [true, false]) {
    const p = setup();
    p.afterOpen = i => {
      if (!i) p.options[0].attrs['aria-disabled'] = 'true';
    };
    if (temporary) p.tick = () => { delete p.options[0].attrs['aria-disabled']; };
    assert.deepEqual(await p.run(), temporary
      ? {status: 'done', count: 3}
      : {status: 'blocked', count: 0, detail: 'disabled', reason: 'select_grade'});
    assert.deepEqual(p.clicks, temporary
      ? ['选择0', '优秀0', '选择1', '良好1', '选择2', '良好2'] : ['选择0']);
  }
});

test('数字进度包含重试前已选行；未经确认的点击不报告，取消后没有后续操作', async () => {
  const p = setup();
  p.select(2, '良好');
  const updates = [];
  const result = await p.run(plan, (...nums) => {
    updates.push(nums);
    if (nums[0] === 2) p.active = false;
  });
  assert.deepEqual(result, {status: 'interrupted', count: 2, detail: 'interrupted', reason: 'open_picker'});
  assert.deepEqual(updates, [[1, 3], [2, 3]]);
  assert.deepEqual(p.clicks, ['选择0', '优秀0']);
  p.active = true;
  p.afterOpen = () => p.panel.add(new Element('div', 'ant-modal-confirm').add(p.forbidden('确定')));
  assert.deepEqual(await p.run(plan, (...nums) => updates.push(nums)),
    {status: 'blocked', count: 2, detail: 'dialog', reason: 'select_grade'});
  assert.deepEqual(updates.at(-1), [2, 3]);
  assert.deepEqual(p.clicks, ['选择0', '优秀0', '选择1']);
});

test('不匹配的教师、课程、选项、弹层、档位或路由变化均停在选级前', async () => {
  for (const mutate of [
    p => p.subject.value = '课程乙', p => p.instructor.value = '教师二',
    p => p.title.value = '确认并提交', p => p.options[0].classes.add(css('disabled-4vGcK')),
    p => p.options[2].classes.add(css('checked-1iu9J')), p => p.options[0].value = '确定',
    p => p.options[1].value = '优秀', p => p.options[0].tagName = 'BUTTON',
    p => p.coverWith(new Element('div', 'ant-modal-wrap').add(p.forbidden('我知道了'))),
    p => p.rows[2].who.value = '新教师', p => p.location.href += '?changed=1',
    p => p.active = false,
  ]) {
    const p = setup();
    p.afterOpen = () => mutate(p);
    assert.notEqual((await p.run()).status, 'done');
    assert.deepEqual(p.clicks, ['选择0']);
  }
});

test('弹层动画等待回读后再继续；执行期间再次运行不重复点', async () => {
  const p = setup();
  p.preventClose = true;
  let ticks = 0;
  p.afterOpen = () => {
    p.title.style.opacity = '0';
    p.options[2].style.opacity = '0';
  };
  p.tick = () => {
    if (++ticks % 12 === 6) p.title.style.opacity = '1';
    if (ticks % 12 === 8) p.options[2].style.opacity = '1';
    if (ticks % 12 === 0) p.panel.hidden = true;
  };
  const first = p.run();
  assert.deepEqual(await p.run(), {status: 'interrupted', count: 0, detail: 'lock', reason: 'precheck'});
  assert.deepEqual(await first, {status: 'done', count: 3});
  assert.equal(ticks, 36);
  assert.equal(p.clicks.length, 6);
});

test('首帧只有选级外壳，内容稍后挂载，不误判为弹窗也不重复开面板', async () => {
  const p = setup();
  let content;
  p.afterOpen = () => {
    content = p.panel.children.pop();
    p.panel.value = '加载中';
    p.cover = p.panel;
  };
  p.tick = () => {
    if (!p.cover) return;
    p.cover = null;
    p.panel.value = '';
    p.panel.add(content);
  };
  assert.deepEqual(await p.run(), {status: 'done', count: 3});
  assert.deepEqual(p.clicks, ['选择0', '优秀0', '选择1', '良好1', '选择2', '良好2']);
});

test('暂停时不代关已打开的弹层，不代点等级；本人关闭后重新读取并续填', async () => {
  const p = setup();
  p.afterOpen = i => { if (i === 1) p.active = false; };
  assert.deepEqual(await p.run(), {status: 'interrupted', count: 1, detail: 'interrupted', reason: 'select_grade'});
  assert.equal(p.read(), null);
  p.active = true;
  p.afterOpen = null;
  assert.deepEqual(await p.run(), {status: 'blocked', count: 0, detail: 'dialog', reason: 'precheck'});
  assert.deepEqual(p.clicks, ['选择0', '优秀0', '选择1']);
  p.panel.style.display = 'none'; // 本人关闭；适配器不会操作遮罩、取消或关闭。
  assert.deepEqual(p.read().rows.map(row => row.grade), ['优秀', '', '']);
  assert.deepEqual(await p.run(), {status: 'done', count: 3});
  assert.deepEqual(p.clicks, ['选择0', '优秀0', '选择1', '选择1', '良好1', '选择2', '良好2']);
});

test('遮挡、开关弹层超时、无回读不重试；进度只计算已核对的行', async () => {
  for (const [state, clicks, reason] of [
    ['obstructed', [], 'open_picker'], ['preventOpen', ['选择0'], 'select_grade'],
    ['preventClose', ['选择0', '优秀0'], 'readback'], ['preventSelect', ['选择0', '优秀0'], 'readback'],
  ]) {
    const p = setup();
    p[state] = true;
    assert.deepEqual(await p.run(), {status: 'interrupted', count: 0, detail: 'timeout', reason});
    assert.deepEqual(p.clicks, clicks);
  }
  const p = setup();
  p.afterOpen = i => { if (i === 1) p.active = false; };
  assert.deepEqual(await p.run(), {status: 'interrupted', count: 1, detail: 'interrupted', reason: 'select_grade'});
  assert.deepEqual(p.clicks, ['选择0', '优秀0', '选择1']);
});

test('中途改名或撤销前一行立即停止；不能用错误计划尝试写入', async () => {
  for (const change of [p => p.rows[2].name.value = '新课程', p => p.select(0, ''), p => p.select(2, '良好')]) {
    const p = setup();
    p.afterSelect = i => { if (i === 1) change(p); };
    assert.deepEqual(await p.run(), {status: 'changed', count: 1, detail: 'changed', reason: 'readback'});
    assert.deepEqual(p.clicks, ['选择0', '优秀0', '选择1', '良好1']);
  }
  for (const input of [null, {...plan, excellent: 0}, {...plan, rows: plan.rows.slice(0, 2)},
    {...plan, rows: [...plan.rows, plan.rows[0]]},
    {...plan, rows: plan.rows.map(r => ({...r, grade: '提交'}))}]) {
    const p = setup();
    const result = await p.run(input);
    assert.notEqual(result.status, 'done');
    assert.match(result.detail, /^[a-z0-9_:-]{1,32}$/);
    assert.deepEqual(p.clicks, []);
  }
});

function complete(p, includeRows = true) {
  const header = new Element('header', '', '您已完成 3 位教师课程评价等级设置。');
  const button = new Element('button', '', '去答题');
  button.action = () => p.clicks.push('去答题');
  p.body.children = [];
  p.body.add(header);
  if (includeRows) {
    plan.rows.forEach((r, i) => p.select(i, r.grade));
    p.body.add(...p.rows.map(r => r.row));
  }
  p.body.add(button);
  p.document.elementFromPoint = () => button;
  return {header, button};
}

test('确认完成声明先回读每门真实等级；独立继续才点去答题，轮询只点击一次', () => {
  const p = setup();
  const {button} = complete(p);
  button.value = '';
  button.add(new Element('span', '', '去答题'));
  assert.equal(p.read(true), null);
  const expected = {completed: true, total: 3, locked: true, state: 'locked', confirmEnabled: false,
    excellent: 1, rows: plan.rows.map(item => ({...item, locked: true}))};
  assert.deepEqual(p.read(), expected);
  assert.deepEqual(p.read(false), expected);
  assert.deepEqual(p.clicks, []);
  assert.deepEqual(p.read(true), {waiting: 'entering_rubric'});
  assert.deepEqual(p.read(true), {waiting: 'entering_rubric'});
  assert.deepEqual(p.clicks, ['去答题']);
});

test('审核后平台先锁定：填写阶段明确回报 locked，绝不再生成提交凭证', async () => {
  for (const replace of [false, true]) {
    const p = setup();
    assert.equal(p.read().state, 'editable');
    if (replace) complete(p);
    else plan.rows.forEach((row, i) => {
      p.select(i, row.grade);
      p.rows[i].button.classes.add(locked);
    });
    assert.deepEqual(await p.run(), {status: 'done', count: 3, detail: 'locked'});
    assert.equal((await p.confirm()).detail, 'unverified');
    assert.deepEqual(p.clicks, []);
  }
  for (const mutate of [p => complete(p, false), p => {
    complete(p);
    p.rows[0].button.value = '良好';
    p.rows[1].button.value = '优秀';
  }]) {
    const p = setup();
    mutate(p);
    assert.equal((await p.run()).status, 'changed');
    assert.deepEqual(p.clicks, []);
  }
});

test('原页在提交前或滚动期间锁定，先逐行比对后只回报完成，不重复发送', async () => {
  for (const phase of ['before', 'scroll', 'replace']) {
    const p = await filledPage();
    const mark = () => p.rows.forEach(row => row.button.classes.add(locked));
    if (phase === 'before') mark();
    if (phase === 'scroll') { p.submit.offscreen = true; p.tick = mark; }
    if (phase === 'replace') complete(p);
    assert.deepEqual(await p.confirm(), {status: 'submitted'});
    assert.equal((await p.confirm()).detail, 'unverified');
    assert.deepEqual(p.clicks, []);
  }
  const p = await filledPage();
  complete(p, false);
  assert.equal((await p.confirm()).status, 'page');
  assert.deepEqual(p.clicks, []);
});

test('完成页预读凭证超时或中途重新加载后，旧回调不能导航，必须重新读完', () => {
  const p = setup();
  const {header} = complete(p);
  assert.equal(p.read().completed, true);
  p.advanceTime(6001);
  assert.equal(p.read(true), null);
  assert.equal(p.read().completed, true);
  header.attrs['aria-busy'] = 'true';
  assert.deepEqual(p.read(), {waiting: 'loading'});
  delete header.attrs['aria-busy'];
  assert.equal(p.read(true), null);
  assert.deepEqual(p.clicks, []);
  assert.equal(p.read().completed, true);
  assert.deepEqual(p.read(true), {waiting: 'entering_rubric'});
  assert.deepEqual(p.clicks, ['去答题']);
});

test('完成证据不能来自弹窗，提交后同人数换姓名或换等级也不能进入答卷', async () => {
  const dialog = setup();
  const {header} = complete(dialog);
  header.attrs.role = 'dialog';
  assert.equal(dialog.read(), null);
  assert.deepEqual(dialog.clicks, []);
  for (const change of [
    p => { p.rows[1].name.value = '变化课程'; },
    p => { p.rows[0].button.value = '良好'; p.rows[1].button.value = '优秀'; },
  ]) {
    const p = await filledPage();
    p.afterSubmit = () => { complete(p); change(p); };
    assert.equal((await p.confirm()).status, 'page');
    assert.equal(p.read().completed, true);
    assert.equal(p.read(true), null);
    assert.deepEqual(p.clicks, ['确认并提交']);
  }
});

test('仅有完成声明不猜等级；按钮异步加载或被遮住时不点，解除后只执行一次', () => {
  const p = setup();
  const {button} = complete(p, false);
  button.hidden = true;
  assert.deepEqual(p.read(), {completed: true, total: 3, locked: true, state: 'locked', confirmEnabled: false});
  assert.deepEqual(p.read(true), {waiting: 'loading'});
  button.hidden = false;
  button.disabled = true;
  assert.deepEqual(p.read(true), {waiting: 'loading'});
  button.disabled = false;
  p.document.elementFromPoint = () => p.body;
  assert.deepEqual(p.read(true), {waiting: 'loading'});
  assert.deepEqual(p.clicks, []);
  p.document.elementFromPoint = () => button;
  assert.deepEqual(p.read(true), {waiting: 'entering_rubric'});
  assert.deepEqual(p.clicks, ['去答题']);
});

test('只读完成页仅保留状态样式，也能回读原始等级而不虚构好评', () => {
  const p = setup();
  complete(p);
  p.rows.forEach((r, i) => r.button.classes = new Set([i ? locked : selected]));
  assert.deepEqual(p.read().rows, plan.rows.map(item => ({...item, locked: true})));
  p.rows[1].button.value = '不合格';
  assert.equal(p.read(), null);
  assert.equal(p.read(true), null);
  assert.deepEqual(p.clicks, []);
});

test('已完成但名单缺行时继续等；未完成的名单加载中也不能当作全部或报错', () => {
  const p = setup();
  p.rows[2].row.hidden = true;
  assert.deepEqual(p.read(), {waiting: 'loading'});
  complete(p);
  assert.deepEqual(p.read(), {waiting: 'loading'});
  assert.deepEqual(p.read(true), {waiting: 'loading'});
  p.rows[2].row.hidden = false;
  assert.equal(p.read().rows.length, 3);
  p.rows[1].button.value = '优秀';
  assert.equal(p.read(true), null); // 预读后名单变化
  assert.deepEqual(p.clicks, []);
});

test('完成页错误域、歧义、冲突、外链、重复或遮挡绝不进入答卷', () => {
  for (const mutate of [
    p => p.location.origin += '.invalid', p => p.location.hash = '#/other',
    p => p.document.hidden = true, p => p.body.add(p.forbidden('去答题')),
    p => p.body.add(p.forbidden('确认并提交')), p => p.body.add(div('', '您已完成3位教师课程评价等级设置。')),
    p => p.rows[2].button.value = '选择', p => p.rows[1].who.value = '教师一',
    (p, {button}) => { button.tagName = 'A'; button.attrs.href = 'https://example.invalid/'; },
    (p, {header}) => header.value = '您已完成 2 位教师课程评价等级设置。',
    (p, {header}) => header.value = '如果您已完成 3 位教师课程评价等级设置，请点击其他操作。',
    p => p.body.add(new Element('div', 'am-modal-wrap', '其他提示').add(p.forbidden('确认'))),
  ]) {
    const p = setup();
    const controls = complete(p);
    mutate(p, controls);
    p.read();
    assert.equal(p.read(true), null);
    assert.deepEqual(p.clicks, []);
  }
});

test('说明框跨轮询只点一次；错页、背景、非明确说明框、夹带其他操作一律不点', () => {
  for (const mutate of [
    null, p => p.location.hash = '#/other', p => p.document.hidden = true,
    (p, modal) => modal.value = '仅供阅读', (p, modal) => modal.value = '提示：同意授权',
    (p, modal) => modal.add(p.forbidden('继续')), p => p.document.elementFromPoint = () => p.body,
  ]) {
    const p = setup();
    const ok = new Element('button', '', '我知道了');
    ok.action = () => p.clicks.push('阅读完毕');
    const modal = new Element('div', 'am-modal-wrap', '提示').add(ok);
    p.coverWith(modal);
    mutate?.(p, modal);
    p.read(); p.read(); p.read(true);
    assert.deepEqual(p.clicks, mutate ? [] : ['阅读完毕']);
  }
});

test('真实说明框：嵌套面板、无障碍隐藏标记和隐藏副本不挡前景操作，绝不点击不可见或危险操作', () => {
  for (const [name, mutate] of [
    ['visible', null],
    ['hidden', dialog => dialog.style.display = 'none'],
    ['transparent', dialog => dialog.style.opacity = '0'],
    ['unrelated', dialog => dialog.value = '提示：其他说明'],
    ['two controls', dialog => dialog.add(new Element('button', '', '我知道了'))],
    ['other action', dialog => dialog.add(new Element('button', '', '继续'))],
    ['challenge', dialog => dialog.add(new Element('input'))],
    ['external', (_, button) => { button.tagName = 'A'; button.attrs.href = 'https://example.invalid'; }],
  ]) {
    const p = setup();
    p.root.attrs.role = 'dialog'; // 整页的容器还包含名额与隐藏的选级面板。
    const button = new Element('button', '', '我知道了');
    button.action = () => p.clicks.push('阅读');
    const duplicate = p.forbidden('我知道了');
    duplicate.hidden = true;
    const dialog = new Element('div', 'custom', '提示' + noticeText).add(button, duplicate);
    dialog.attrs['aria-hidden'] = 'true';
    p.root.add(dialog);
    p.document.elementFromPoint = () => button;
    mutate?.(dialog, button);
    p.read(true);
    p.read();
    assert.deepEqual(p.clicks, name === 'visible' ? ['阅读'] : [], name);
  }
});

test('锁定页原名额与实际分配必须相符；底栏禁用无法掩盖名额矛盾', async () => {
  for (const lockRows of [true, false]) {
    const p = await filledPage();
    p.submit.disabled = true;
    if (lockRows) p.rows.forEach(r => r.button.classes.add(locked));
    p.counts.value = '2优秀1良好或合格或不合格';
    assert.equal(p.read(), null);
    assert.equal((await p.run()).status, 'changed');
    assert.deepEqual(p.clicks, []);
  }
});

test('选项和剩余名额分两帧更新时只等回读，不重复点击', async () => {
  const p = setup();
  p.afterSelect = () => {
    const actual = p.counts.value;
    p.counts.value = '1优秀2良好或合格或不合格';
    p.tick = () => { p.counts.value = actual; p.tick = null; };
  };
  assert.deepEqual(await p.run(), {status: 'done', count: 3});
  assert.deepEqual(p.clicks, ['选择0', '优秀0', '选择1', '良好1', '选择2', '良好2']);
});

test('无已核对方案或两行互换时不提交；结果不明时即使重新执行也不重复提交', async () => {
  const empty = setup();
  assert.equal((await empty.confirm()).detail, 'unverified');
  const changed = await filledPage();
  changed.select(0, '良好'); changed.select(1, '优秀');
  assert.equal((await changed.confirm()).status, 'page');
  assert.deepEqual(changed.clicks, []);
  const p = await filledPage();
  assert.equal((await p.confirm()).detail, 'unconfirmed');
  assert.equal((await p.confirm()).detail, 'already_sent');
  await p.run();
  assert.equal((await p.confirm()).detail, 'already_sent');
  assert.deepEqual(p.clicks, ['确认并提交']);
});

test('提交后同页变为完成声明可确认成功；未知跳转与无关二次弹窗都不能当作成功', async () => {
  const done = await filledPage();
  done.afterSubmit = () => complete(done);
  assert.deepEqual(await done.confirm(), {status: 'submitted'});
  assert.deepEqual(done.clicks, ['确认并提交']);
  const changed = await filledPage();
  changed.afterSubmit = () => {
    changed.location.hash = '#/other';
    changed.location.href = changed.location.origin + changed.location.pathname + changed.location.hash;
  };
  assert.equal((await changed.confirm()).status, 'page');
  for (const title of ['确认删除？', '是否退出？', '提示', '确认提交等级并授权？']) {
    const p = await filledPage();
    p.afterSubmit = () => p.coverWith(new Element('div', 'am-modal-wrap', title)
      .add(p.forbidden('取消'), p.forbidden('确定')));
    assert.equal((await p.confirm()).detail, 'dialog');
    assert.deepEqual(p.clicks, ['确认并提交']);
  }
});

async function offlineBrowser(t) {
  const {chromium} = require(require.resolve('playwright', {
    paths: [__dirname, join(process.env.LOCALAPPDATA || '', 'CampusMap/test-tools')],
  }));
  const executablePath = process.env.TEACHING_CHROMIUM;
  const useEdge = !executablePath && process.platform === 'win32' && !existsSync(chromium.executablePath());
  const browser = await chromium.launch({headless: true, executablePath, channel: useEdge ? 'msedge' : undefined});
  t.after(() => browser.close());
  return browser;
}

test('离线 Chromium：19 位已完成，原生与非标准按钮真实倒计时 5 秒后关闭说明并进入答题', async t => {
  const browser = await offlineBrowser(t);
  await Promise.all(['button', 'div'].map(async tag => {
    const width = tag === 'button' ? 320 : 412;
    const page = await browser.newPage({offline: true, serviceWorkers: 'block', isMobile: true,
      hasTouch: true, viewport: {width, height: 660}, deviceScaleFactor: 3});
    const requests = [];
    page.on('request', request => requests.push(request.resourceType()));
    const result = await page.evaluate(async ({source, tag, noticeText}) => {
      const addr = new URL('https://jpv2-2.mycospxk.com/wx/ver4.5.0/index.html#/my-task-score-level/final/mock/term/0');
      const read = advance => new Function('location', 'advance', source + '\nreturn readGradeRows(advance)')(addr, advance);
      document.head.innerHTML = '<meta name="viewport" content="width=device-width,initial-scale=1">';
      document.body.innerHTML = `<style>
        #popup {position:fixed;inset:0;display:grid;place-items:center;background:#0006}
        section {background:white;padding:16px;width:75%}
        #notice,#go {display:block;text-align:center;padding:12px;background:blue;color:white}
        #notice span,#go span {pointer-events:none}
        #go {position:fixed;bottom:0;left:0;right:0}
      </style><header>您已完成19位教师课程评价等级设置。</header>
      ${Array.from({length: 19}, (_, i) => `<div class="row FinalSetScoreLevel_wrapClassName-new">
        <div class="FinalSetScoreLevel_rowCourseName-new">课程${i}</div>
        <div class="FinalSetScoreLevel_rowCourseTeacherName-new">教师${i}</div>
        <div class="FinalSetScoreLevel_listButtonDisabled-new">${i < 6
          ? '优秀 😀<img alt="提示">' : '良好'}</div></div>`).join('')}
      <button id="go"><span>去答题</span></button>
      <div id="popup" class="${tag === 'button' ? 'am-modal-wrap' : 'custom'}">
        <section ${tag === 'button' ? 'role="alertdialog" aria-modal="true"' : ''}>
        <div><h2 class="FinalSetScoreLevel_modalHeader-new">提示</h2><p>${noticeText}</p></div>
        <footer><${tag} id="notice" class="is-loading" aria-disabled="true"><span>我知道了</span></${tag}></footer>
        </section></div>`;
      const taps = [];
      const notice = document.getElementById('notice');
      const go = document.getElementById('go');
      const popup = document.getElementById('popup');
      notice.disabled = true;
      let nativeCalls = 0;
      const native = notice.click.bind(notice);
      notice.click = () => { nativeCalls++; if (tag === 'button') native(); }; // div 模拟 click 未派发事件
      notice.addEventListener('click', event => {
        taps.push([event.target.id, notice.disabled, event.bubbles, event.cancelable]);
        if (event.target === notice && !notice.disabled) popup.remove();
      });
      go.addEventListener('click', event => taps.push([event.target.id]));
      const start = performance.now();
      let waiting = true;
      while (performance.now() - start < 5000) {
        const remaining = Math.ceil((5000 - (performance.now() - start)) / 1000);
        notice.firstChild.textContent = `我知道了（${remaining}秒）`;
        waiting = read(tag === 'button')?.waiting === 'notice' && !taps.length && !nativeCalls && waiting;
        await new Promise(resolve => setTimeout(resolve, 200));
      }
      notice.disabled = false;
      notice.className = 'active';
      notice.removeAttribute('aria-disabled');
      notice.firstChild.textContent = '我知道了';
      const dismiss = read(tag === 'div');
      const completed = read(false);
      const advance = read(true);
      read(true);
      return {waiting, dismiss, completed, advance, taps, nativeCalls, dismissed: !popup.isConnected};
    }, {source, tag, noticeText});
    await page.close();
    assert.deepEqual(requests, []);
    assert.deepEqual(result, {
      waiting: true, dismiss: {waiting: 'notice'},
      completed: {completed: true, total: 19, excellent: 6, state: 'locked', locked: true, confirmEnabled: false,
        rows: Array.from({length: 19}, (_, i) => ({
          course: '课程' + i, teacher: '教师' + i, grade: i < 6 ? '优秀' : '良好', locked: true,
        }))},
      advance: {waiting: 'entering_rubric'}, taps: [['notice', false, true, true], ['go']],
      nativeCalls: 1, dismissed: true,
    }, tag);
  }));
});

test('离线 Chromium：不同尺寸、重注入、动态说明与同页完成后跳转只执行一次',
  async t => {
    const browser = await offlineBrowser(t);
    for (const width of [320, 412]) {
      const page = await browser.newPage({offline: true, serviceWorkers: 'block', viewport: {width, height: 660}});
      const requests = [];
      page.on('request', request => requests.push(request.resourceType()));
      const result = await page.evaluate(async ({source, plan}) => {
        const addr = new URL('https://jpv2-2.mycospxk.com/wx/ver4.5.0/index.html#/my-task-score-level/final/mock/term/0');
        const invoke = expression => new Function('location', 'plan', source + '\nreturn ' + expression)(addr, plan);
        const taps = [];
        document.body.innerHTML = '<style>span{pointer-events:none;} .am-modal-wrap{position:fixed;inset:0;background:white}</style>' +
          '<main><header>您本次需要评价3位教师课程，各评价等级可选择人数为：' +
          '<div class="FinalSetScoreLevel_countInfo-unit">0优秀0良好或合格或不合格</div></header>' +
          '<div>请先选择教师课程等级再答卷，优秀90-100分，良好75-90分</div>' +
          plan.rows.map(row => '<div class="FinalSetScoreLevel_wrapClassName-unit">' +
            '<div class="FinalSetScoreLevel_rowCourseName-unit">' + row.course + '</div>' +
            '<div class="FinalSetScoreLevel_rowCourseTeacherName-unit">' + row.teacher + '</div>' +
            '<div class="FinalSetScoreLevel_listButton-unit">' + row.grade + '</div></div>').join('') +
          '<button id="submit">确认并提交</button></main>' +
          '<div class="am-modal-wrap">提示：请阅读说明。<button id="notice"><span>我知道了（5秒）</span></button></div>';
        const listen = (id, handler) => document.getElementById(id).addEventListener('click', e => {
          taps.push(id);
          handler?.(e);
        });
        listen('notice');
        const countdown = invoke('readGradeRows()');
        const initial = [...taps];
        document.querySelector('#notice span').textContent = '我知道了';
        invoke('readGradeRows()'); invoke('readGradeRows()');
        document.querySelector('.am-modal-wrap').remove();
        listen('submit', () => {
          document.body.insertAdjacentHTML('beforeend',
            '<div role="dialog" class="am-modal-wrap">评价等级确认提交后不可修改。' +
            '<button id="cancel">取消</button><a id="confirm"><span>确定</span></a></div>');
          listen('cancel');
          listen('confirm', () => {
            document.body.innerHTML = '<header>您已完成 3 位教师课程评价等级设置。</header><button id="go"><span>去答题</span></button>';
            listen('go');
          });
        });
        const apply = await invoke('applyTeachingGrades(plan, () => true)');
        const submit = await invoke('confirmTeachingGrades(() => true)');
        const completed = invoke('readGradeRows()');
        const advance = invoke('readGradeRows(true)');
        invoke('readGradeRows(true)');
        return {countdown, initial, apply, submit, completed, advance, taps};
      }, {source, plan});
      await page.close();
      assert.deepEqual(requests, []);
      assert.deepEqual(result, {
        countdown: {waiting: 'notice'}, initial: [], apply: {status: 'done', count: 3},
        submit: {status: 'submitted'},
        completed: {completed: true, total: 3, state: 'locked', locked: true, confirmEnabled: false},
        advance: {waiting: 'entering_rubric'}, taps: ['notice', 'submit', 'confirm', 'go'],
      });
    }
  });

test('Android 实际 roster 包装：后台与验证阻断，过期透明登录层不阻断 19 行名单、提示或去答题', async t => {
  const browser = await offlineBrowser(t);
  const page = await browser.newPage({offline: true, serviceWorkers: 'block', viewport: {width: 360, height: 720}});
  const files = name => readFileSync(join(__dirname, '../android/app/src/main', name), 'utf8');
  const kt = files('kotlin/com/one/huaji/TeachingWebForms.kt');
  const visibility = /val verificationVisible = """([\s\S]*?)"""/.exec(kt)[1];
  const probe = /fun read\(code: String\)[\s\S]*?val probe = """([\s\S]*?)"""/.exec(kt)[1];
  const roster = /read\(script\(page, "teaching_grades\.js"\) \+ """([\s\S]*?)"""/.exec(kt)[1];
  const href = 'https://jpv2-2.mycospxk.com/wx/ver4.5.0/index.html#/my-task-score-level/one/two/three/four';
  const script = advance => probe.trim()
    .replace('${JSONObject.quote(url)}', JSON.stringify(href))
    .replace('$verificationVisible', () => visibility)
    .replace('$code', () => source + roster
      .replace('${call.argument<Boolean>("advance") == true}', String(advance))
      .replace('$detail', () => files('assets/teaching_roster.js')));
  const requests = [];
  page.on('request', req => requests.push(req.resourceType()));
  const actual = await page.evaluate(({href, read, advance, noticeText}) => {
    const url = new URL(href);
    const invoke = (code = read) => Function('location', 'return ' + code)(url);
    const taps = [];
    document.body.innerHTML = `<style>
      #overlay{position:fixed;inset:0;background:#0006;padding:60px 24px}
      #go{position:fixed;bottom:0;left:0;right:0}
      aside{position:fixed;top:0;left:0;z-index:2}
    </style><main><header>您已完成19位教师课程评价等级设置。</header>
    ${Array.from({length: 19}, (_, i) => `<div class="FinalSetScoreLevel_wrapClassName-X">
      <div class="FinalSetScoreLevel_rowCourseName-X">模拟课程${i}</div>
      <div class="FinalSetScoreLevel_rowCourseTeacherName-X">示例教师${i}</div>
      <div class="FinalSetScoreLevel_listButtonDisabled-Z">${i < 6 ? '优秀 😀<img alt="提示">' : '良好'}</div>
    </div>`).join('')}<button id="go">去答题</button></main>
    <aside><div class="Login_sliderVerify-old">验证</div></aside>
    <div role="alertdialog" id="overlay"><div>提示</div><p>${noticeText}</p>
      <button id="notice"><span>我知道了</span></button></div>`;
    const overlay = document.getElementById('overlay');
    document.getElementById('notice').onclick = e => { taps.push(e.target.id); overlay.remove(); };
    document.getElementById('go').onclick = e => taps.push(e.target.id);
    const old = document.querySelector('aside');
    const blocked = invoke();
    old.style.opacity = '0';
    Object.defineProperty(document, 'hidden', {configurable: true, value: true});
    const hidden = invoke(advance);
    delete document.hidden;
    url.hash += '?changed';
    const stale = invoke();
    url.href = href;
    const before = [...taps];
    const notice = invoke(advance);
    const snapshot = invoke();
    const entered = invoke(advance);
    return {blocked, hidden, stale, before, notice, entered, taps, count: snapshot?.rows?.length,
      locked: snapshot?.locked, excellent: snapshot?.excellent};
  }, {href, read: script(false), advance: script(true), noticeText});
  assert.deepEqual(requests, []);
  assert.deepEqual(actual, {
    blocked: {error: 'challenge'}, hidden: {waiting: 'hidden'}, stale: null, before: [],
    notice: {waiting: 'notice'}, count: 19, locked: true, excellent: 6,
    entered: {waiting: 'entering_rubric'}, taps: ['notice', 'go'],
  });
});
