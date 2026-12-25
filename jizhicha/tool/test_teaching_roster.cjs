'use strict';

const assert = require('node:assert/strict');
const {readFileSync} = require('node:fs');
const {join} = require('node:path');
const {test} = require('node:test');
const {Script} = require('node:vm');

const source = readFileSync(
  join(__dirname, '../android/app/src/main/assets/teaching_roster.js'), 'utf8',
);
const script = new Script(source);
const diagnostic = new Script('((teachingDiagnostics) => ' + source + ')(true)');
const origin = 'https://jpv2-2.mycospxk.com';
const pathname = '/wx/ver4.5.0/index.html';
const hash = '#/my-task-score-level/final/fixture/term/0';
const el = (tagName, ...children) => ({
  nodeType: 1, tagName, getAttribute: () => null,
  childNodes: children.map(c => typeof c === 'string' ? {nodeType: 3, nodeValue: c} : c),
});
const box = (...items) => el('DIV', ...items);
const span = (...items) => el('SPAN', ...items);
const choice = () => el('BUTTON', span(span('选'), span('择')));
const row = (course, teacher, button = choice()) =>
  box(el('IMG'), box(span(course), box(teacher)), box(button));
const header = (total, excellent, other) => box(
  '您本次需要评价 ', span(String(total)), ' 位教师课程，各评价等级可选择人数为：',
  box(span(excellent + ' 优秀'), span(String(other)), '良好', span('或'), '合格或不合格'),
  box('请先选择教师课程等级再答卷，不同等级对应不同答卷分数区段，其中优秀 90-100分，良好 75-90分，合格 60-75分，不合格 0-60分。'),
);
function extract(body, location = {origin, pathname, hash}, reader = script, hidden = false) {
  const data = reader.runInNewContext({
    location, document: {body, hidden},
    getComputedStyle: node => node.style || {},
  }, {timeout: 1000});
  return JSON.parse(JSON.stringify(data));
}

test('19 条教师课程按原顺序返回，名额和名字均取自页面', () => {
  const rows = Array.from({length: 19}, (_, i) => ({
    course: '课程 ' + (i % 15), teacher: '教师 ' + (i % 18),
  }));
  const body = box(header(19, 6, 13), ...rows.map(({course, teacher}) => row(course, teacher)),
    el('BUTTON', '确认并提交'), box('提示', el('BUTTON', '我知道了')));
  assert.deepEqual(extract(body), {total: 19, excellent: 6, rows});
});

test('兼容不同名额、平铺字段、嵌套文字与图标，排除隐藏副本', () => {
  const hidden = row('旧课', '旧教师');
  hidden.style = {display: 'none'};
  const body = box(header(1, 0, 1), hidden,
    box(span('课', span('程')), span('教师'), el('BUTTON', '选择', el('IMG'))));
  assert.deepEqual(extract(body), {total: 1, excellent: 0, rows: [{course: '课程', teacher: '教师'}]});
});

test('缺行、重复、字段不全、已选、禁用、名额矛盾及多份问卷均拒绝', () => {
  const one = row('课程', '教师');
  const differentBands = header(1, 1, 0);
  differentBands.childNodes.at(-1).childNodes[0].nodeValue =
    '请先选择教师课程等级再答卷，优秀85-100分，良好70-85分';
  const disabled = choice();
  disabled.disabled = true;
  for (const body of [
    box(differentBands, one),
    box(header(2, 1, 1), one),
    box(header(2, 1, 1), one, row('课 程', '教师')),
    box(header(1, 1, 0), box(span('课程'), choice())),
    box(header(1, 1, 0), box(box(span('课程'), span('（实验）')), box(), choice())),
    box(header(1, 1, 0), box(box(box(span('课程'), span('（实验）')), box()), choice())),
    box(header(1, 1, 0), row('课程', '教师', span('优秀'))),
    box(header(1, 1, 0), row('课程', '已\u200b提交')),
    box(header(1, 1, 0), row('\u200b', '教师')),
    box(header(1, 1, 0), row('课程', '\u200b')),
    box(header(1, 1, 0), row('课程', '教师', disabled)),
    box(header(1, 2, 0), one),
    box(header(1, '-', 1), one),
    box(header(1, 1, 0), header(1, 1, 0), one),
    box(header(1, 1, 0), one, row('新课', '教师')),
  ]) assert.equal(extract(body), null);
});

test('非指定站点、其他路径、首页和登录页均不返回名单，不读表单', () => {
  const valid = box(header(1, 1, 0), row('课程', '教师'));
  for (const location of [
    {origin: origin + '.invalid', pathname},
    {origin: origin.replace('https:', 'http:'), pathname},
    {origin, pathname: '/wx-other/index.html'},
  ]) assert.equal(extract(valid, location), null);
  assert.equal(extract(box('问卷调研', '问卷类型：期末评价')), null);
  let reads = 0;
  const input = el('INPUT');
  for (const key of ['value', 'textContent', 'childNodes', 'type']) {
    Object.defineProperty(input, key, {get() { reads++; throw new Error(); }});
  }
  assert.equal(extract(box('选择学校', input, '登录')), null);
  assert.equal(extract(box(valid, box('登录', input))), null);
  assert.equal(reads, 0);
});

test('允许分隔符、图标与多层包裹，诊断和默认成功响应一致', () => {
  const title = box('您本次需要评价1位教师课程，各评价等级可选择人数为：',
    span('1优秀'), '｜', span('0', box(span('良好'), '或', span('合格'), '或', span('不合格'))),
    '请先选择教师课程等级再答卷，优秀：90－100分；良好：75至90分');
  const icon = span();
  icon.getAttribute = name => name === 'class' ? 'van-icon van-icon-arrow' : null;
  const body = box(title, box(icon, box(box(box(span('课程'), box('教师')))),
    box(el('BUTTON', span('选择'), el('I', '\ue031'), span('▼')))));
  const expected = {total: 1, excellent: 1, rows: [{course: '课程', teacher: '教师'}]};
  assert.deepEqual(extract(body), expected);
  assert.deepEqual(extract(body, undefined, diagnostic), expected);
});

test('仅在显式启用时返回固定阶段码和数量，不回传异常原文、课程或教师', () => {
  const one = row('独立课程文本', '独立教师文本');
  const bands = header(1, 1, 0);
  bands.childNodes.at(-1).childNodes[0].nodeValue = '请先选择教师课程等级再答卷，优秀80-100分';
  let deep = box('内容');
  for (let i = 0; i < 85; i++) deep = box(deep);
  const unsupported = box();
  unsupported.getAttribute = () => { throw new Error('不要输出原文'); };
  for (const [error, choices, body, location, counts] of [
    ['origin', 0, box(one), {origin: 'https://invalid.example', pathname}],
    ['page', 0, null],
    ['page', 0, box('登录', el('INPUT'))],
    ['header', 1, box(header(1, '?', 0), one)],
    ['bands', 1, box(bands, one), undefined, {total: 1, excellent: 1}],
    ['counts', 1, box(header(2, 1, 1), one), undefined, {total: 2, excellent: 1}],
    ['row', 1, box(header(1, 1, 0), box(span('缺教师'), choice())), undefined,
      {total: 1, excellent: 1, row: 1, fields: 1, depth: 2}],
    ['duplicate', 2, box(header(2, 1, 1), one, one), undefined,
      {total: 2, excellent: 1, row: 2, fields: 2, depth: 3}],
    ['limit', 0, deep],
    ['unsupported', 0, unsupported],
  ]) {
    assert.equal(extract(body, location), null);
    assert.deepEqual(extract(body, location, diagnostic), {error, choices, ...counts});
  }
  const truthy = new Script('((teachingDiagnostics) => ' + source + ')(1)');
  assert.equal(extract(null, undefined, truthy), null);
});

test('失败时只报第一个异常行的序号、候选字段数和层次，不含已读取的数据', () => {
  const first = row('不可出现在日志中的课程', '不可出现在日志中的教师');
  const broken = box(box(box(span('课程甲'), span('教师乙'), span('未知字段'))), box(choice()));
  const body = box(header(3, 0, 3), first, broken, row('课程二', '教师二'));
  const location = {origin, pathname, hash, href: '敏感地址'};
  assert.equal(extract(body, location), null);
  assert.deepEqual(extract(body, location, diagnostic), {
    error: 'row', choices: 3, total: 3, excellent: 0, row: 2, fields: 3, depth: 4,
  });
  const buttons = Array.from({length: 1001}, () => el('BUTTON', '选择'));
  assert.deepEqual(extract(box(header(1, 1, 0), ...buttons), undefined, diagnostic), {
    error: 'counts', choices: 999, total: 1, excellent: 1,
  });
  const fields = Array.from({length: 1001}, () => span('字段'));
  assert.deepEqual(extract(box(header(1, 1, 0), box(...fields, choice())), undefined, diagnostic), {
    error: 'row', choices: 1, total: 1, excellent: 1, row: 1, fields: 999, depth: 1,
  });
});

test('诊断回退也不采集后台、错误路由或已完成页残留的列表', () => {
  const valid = box(header(1, 1, 0), row('课程', '教师'));
  for (const route of ['', '#/my-task-score-level/a/b/c', '#/my-task/details/example']) {
    assert.deepEqual(extract(valid, {origin, pathname, hash: route}, diagnostic), {error: 'page', choices: 0});
  }
  assert.deepEqual(extract(valid, {origin, pathname: '/wx/other/index.html', hash}, diagnostic),
    {error: 'origin', choices: 0});
  assert.deepEqual(extract(valid, undefined, diagnostic, true), {error: 'page', choices: 0});
  assert.equal(extract(box('您已完成1位教师课程评价等级设置', valid)), null);
});

test('多层单项包裹与空装饰不会冒充字段，未知空字段和带内容的装饰仍拒绝', () => {
  const decoration = (name, value, ...children) => {
    const element = box(...children);
    element.getAttribute = attr => attr === name ? value : null;
    return element;
  };
  const decorated = extra => box(header(1, 0, 1), box(
    box(box(box(span('分层课程')), decoration('role', 'separator'), box('分层教师'))),
    extra, box(box(decoration('class', 'van-hairline--top'), choice()))));
  for (const icon of ['van-divider', 'row__separator', 'spacer', 'clearfix']) {
    assert.deepEqual(extract(decorated(decoration('class', icon))), {
      total: 1, excellent: 0, rows: [{course: '分层课程', teacher: '分层教师'}],
    });
  }
  assert.equal(extract(decorated(box())), null);
  assert.equal(extract(decorated(decoration('class', 'van-divider', '未知信息'))), null);
});

test('额外已评行、选中控件、禁用父级及补空缺的标题均不能作为未选名单', () => {
  const marked = (attr, child) => {
    const element = box(child);
    element.getAttribute = name => name === attr ? 'true' : null;
    return element;
  };
  const head = header(1, 1, 0);
  for (const body of [
    box(head, row('课程', '教师'), row('其他课', '其他教师', span('已评'))),
    box(head, row('课程', '教师'), row('其他课', '其他教师', span('优秀'))),
    box(head, row('课程', '教师', marked('aria-disabled', choice()))),
    box(head, row('课程', '教师', marked('aria-checked', choice()))),
    box(head, marked('aria-selected', choice())),
    box(head, span('教师'), choice()),
  ]) {
    assert.equal(extract(body), null);
    const report = extract(body, undefined, diagnostic);
    assert.equal(['row', 'counts'].includes(report.error), true);
    assert.equal(report.choices, 1);
    assert.equal(report.total, 1);
    assert.equal(report.excellent, 1);
  }
});
