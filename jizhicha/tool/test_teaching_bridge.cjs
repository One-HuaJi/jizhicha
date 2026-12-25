'use strict';

// 只在断网 about:blank 运行。URL 只是传入函数的内存对象，不导航到平台。
// 这里验证实际 Android JS 包装、轮询与清理表达式；JVM 的线程调度、消息回调另由 Android 测试覆盖。
const assert = require('node:assert/strict');
const {randomUUID} = require('node:crypto');
const {existsSync, readFileSync} = require('node:fs');
const {join} = require('node:path');
const {test, before, after} = require('node:test');
const {chromium} = require(require.resolve('playwright', {
  paths: [__dirname, join(process.env.LOCALAPPDATA || '', 'CampusMap/test-tools')],
}));

const source = file => readFileSync(join(__dirname, '../android/app/src/main', file), 'utf8');
const scripts = {
  grades: source('assets/teaching_grades.js'),
  rubric: source('assets/teaching_rubric.js'),
};
const kt = source('kotlin/com/one/huaji/TeachingWebForms.kt');
const run = kt.slice(kt.lastIndexOf('private fun run('));
function extract(text, pattern, name) {
  const match = pattern.exec(text);
  assert.ok(match, 'Android 桥接契约变更，请复核 ' + name);
  return match[1];
}
const action = extract(run, /val action = """([\s\S]+?)"""\.trimIndent\(\)/, 'run.action');
const query = extract(run, /evaluateJavascript\("(window\['\$key'\] \|\| null)"\)/, 'poll');
const remove = extract(run, /evaluateJavascript\("(delete window\['\$key'\])", null\)/, 'finish');
const limit = Number(extract(run, /it\.length <= (\d+)/, 'slot length'));
const apply = extract(kt, /run\(page, url, js, "(\$fn\(\$args,active,progress\))"/, 'apply');
const advance = extract(kt, /"(active\(\) \? advanceTeachingRubric\(\) : 'interrupted')"/, 'advance');
const base = 'https://jpv2-2.mycospxk.com/wx/ver4.5.0/index.html#/';
const routes = {
  grades: base + 'my-task-score-level/one/two/three/four',
  course: base + 'my-task/answer-final-evaluate?demo=1',
  list: base + 'my-task/details/demo',
};
const slotKey = () => 'teaching_' + randomUUID().replaceAll('-', '');
const gradePlan = {excellent: 1, rows: [
  {course: '模拟课程', teacher: '示例甲', grade: '优秀'},
  {course: '模拟课程', teacher: '示例乙', grade: '良好'},
]};
const plan = {
  course: '模拟课程', teacher: '示例乙', maxima: Array(10).fill(10),
  scores: [8, ...Array(9).fill(9)], score: 89, comment: '练习 "$&" $key\n第二行', fullScoreReason: '',
};

function draft(kind, data) {
  const fn = kind === 'grades' ? 'applyTeachingGrades' : 'applyTeachingRubric';
  assert.ok(kt.includes('"' + fn + '"'), 'Android 未绑定 ' + fn);
  return apply.replace('$fn', fn).replace('$args', () => JSON.stringify(data));
}

let browser;
before(async () => {
  const executablePath = process.env.TEACHING_CHROMIUM;
  const edge = !executablePath && process.platform === 'win32' && !existsSync(chromium.executablePath());
  browser = await chromium.launch({headless: true, executablePath, channel: edge ? 'msedge' : undefined});
});
after(async () => browser?.close());

async function fixture(t, route) {
  const page = await browser.newPage({offline: true, serviceWorkers: 'block', viewport: {width: 320, height: 640}});
  const errors = [];
  page.on('request', r => errors.push('unexpected request: ' + r.resourceType()));
  page.on('pageerror', e => errors.push(e.message));
  await page.evaluate(url => {
    window.mock = {url: new URL(url), clicks: [], writes: [], progress: []};
    // 网页本身即使定义了同名函数也不能替换包装内的实现，注入后不能把助手函数泄漏到 window。
    mock.names = ['active', 'progress', 'publish', 'current', 'slot', 'revision', 'readGradeRows',
      'applyTeachingGrades', 'readTeachingRubric', 'applyTeachingRubric', 'advanceTeachingRubric'];
    mock.marker = Object.freeze({});
    for (const key of mock.names) window[key] = mock.marker;
    document.addEventListener('click', event => {
      event.preventDefault();
      mock.clicks.push(event.target.textContent);
    }, true);
    document.body.innerHTML = '<main>正在加载</main>';
  }, routes[route]);
  t.after(async () => {
    try {
      assert.equal(page.url(), 'about:blank');
      assert.deepEqual(errors, []);
      assert.deepEqual(await page.evaluate(() => ({
        pollution: mock.names.filter(k => window[k] !== mock.marker),
        slots: Object.keys(window).filter(k => /^teaching_[0-9a-f]{32}$/.test(k)),
        locked: !!window[Symbol.for('jizhicha.teaching.draft.inProgress')],
      })), {pollution: [], slots: [], locked: false});
    } finally {
      await page.close();
    }
  });
  return page;
}

async function start(page, kind, expression, opts = {}) {
  const key = opts.key || slotKey();
  const url = opts.url || await page.evaluate(() => mock.url.href);
  const bindings = {
    key, expires: Date.now() + (opts.ttl ?? 10000), script: scripts[kind], expression,
    // 离线文档没有外部页面阻断条件；不从应用提取其他页面的检测代码。
    blockingChallenge: 'false',
  };
  // 一次性替换模板变量；绝不对脚本或用户评语再做第 2 轮 Kotlin 插值。
  const code = action.replace(/\$\{JSONObject\.quote\(url\)\}|\$(\w+)/g, (token, name) => {
    if (!name) return JSON.stringify(url);
    assert.ok(Object.hasOwn(bindings, name), '未识别的 Kotlin 模板变量：' + token);
    return bindings[name];
  });
  const ok = await page.evaluate(code => Function('location', 'return ' + code.trim())(mock.url), code);
  assert.equal(ok, opts.ok ?? true);
  return key;
}

const poll = (page, key) => page.evaluate(query.replace('$key', key));
const cancel = (page, key) => page.evaluate(remove.replace('$key', key));
async function complete(page, key) {
  const expression = query.replace('$key', key);
  await page.waitForFunction('!!(' + expression + ')?.result', null, {timeout: 5000});
  const value = await poll(page, key);
  assert.ok(JSON.stringify(value).length <= limit, '真实 Android 轮询会丢弃过长的槽位');
  await cancel(page, key);
  assert.equal(await poll(page, key), null);
  return value;
}
async function invoke(page, kind, expression) {
  return complete(page, await start(page, kind, expression));
}

async function course(t) {
  const page = await fixture(t, 'course');
  await page.evaluate(() => {
    const row = '<div class="index_subjectItem-fake"><div class="index_sliderBox-fake">' +
      '<span class="index_initState-fake">未填</span><div class="index_silderTips-fake"><span>0</span><span>10</span></div>' +
      '<span class="index_sliderToolTip-fake">0</span><div class="index_sliderInput-fake">' +
      '<input type="number" min="0" max="10"></div></div></div>';
    document.body.innerHTML = '<div class="TaskMainContent_main-fake">' +
      '<div class="TaskMainContent_course_name_inner-fake">模拟课程</div>' +
      '<div class="TaskMainContent_subTab-fake"><span class="TaskMainContent_active-fake">示例乙</span></div>' +
      '<div class="TaskMainContent_liveScore-fake"><span>0分</span>[75,90)</div>' + row.repeat(10) +
      '<div class="index_subjectItem-fake"><div class="index_numCount-fake">输入字0/300</div>' +
      '<textarea class="index_UEditoTextarea-fake" placeholder="请输入您的回答"></textarea></div>' +
      '<button>提交</button></div>';
    document.addEventListener('input', ({target}) => {
      const slot = window[mock.key];
      if (slot?.count) mock.progress.push([slot.count, slot.total]);
      mock.writes.push(target.value);
      if (target.type === 'number') {
        const root = target.closest('.index_sliderBox-fake');
        root.querySelector('.index_initState-fake').remove();
        root.querySelector('.index_sliderToolTip-fake').textContent = target.value;
        const total = Array.from(document.querySelectorAll('input')).reduce((s, n) => s + +n.value, 0);
        document.querySelector('.TaskMainContent_liveScore-fake span').textContent = total + '分';
      } else {
        document.querySelector('.index_numCount-fake').textContent = '输入字' + target.value.length + '/300';
      }
      mock.afterWrite?.();
    });
  });
  return page;
}

test('原生异步包装：真实等级回读得到完整进度，冲突在写入前终止，不重复注入全局函数', async t => {
  const page = await fixture(t, 'grades');
  await page.evaluate(rows => {
    document.body.innerHTML = '<main><header><div class="FinalSetScoreLevel_countInfo-mock">' +
      '您本次需要评价2位教师课程，各评价等级可选择人数为：0优秀0良好或合格或不合格</div></header>' +
      '<p>请先选择教师课程等级再答卷，优秀：90-100分，良好：75-90分</p>' +
      rows.map(r => '<div class="FinalSetScoreLevel_wrapClassName-fake">' +
        '<span class="FinalSetScoreLevel_rowCourseName-fake">' + r.course + '</span>' +
        '<span class="FinalSetScoreLevel_rowCourseTeacherName-fake">' + r.teacher + '</span>' +
        '<button class="FinalSetScoreLevel_listButton-fake" disabled>' + r.grade + '</button></div>').join('') +
      '<button disabled>确认并提交</button></main>';
  }, gradePlan.rows);
  assert.deepEqual(await invoke(page, 'grades', draft('grades', gradePlan)),
    {count: 2, total: 2, result: {status: 'done', count: 2, detail: 'locked'}});
  const wrong = structuredClone(gradePlan);
  wrong.rows.reverse();
  wrong.rows[0].teacher = '名单外';
  const reply = await invoke(page, 'grades', draft('grades', wrong));
  assert.equal(reply.result.status, 'changed');
  assert.equal(reply.result.count, 0);
  assert.deepEqual(await page.evaluate(() => mock.clicks), []);
});

test('同步列表：等待、弹窗阻挡、单次前进、同页重注入防重，均穿过原生结果槽', async t => {
  const page = await fixture(t, 'list');
  const next = async () => (await invoke(page, 'rubric', advance)).result;
  assert.equal((await next()).status, 'wait');
  await page.evaluate(() => {
    document.body.innerHTML = '<main>我的问卷　1 未完成评价<article>模拟课程 授课教师：示例乙　进行中</article></main>' +
      '<div role="dialog">请仔细核对<button>确认</button></div>';
  });
  assert.deepEqual(await next(), {status: 'blocked', detail: 'dialog'});
  await page.evaluate(() => document.querySelector('[role="dialog"]').remove());
  assert.deepEqual(await next(), {status: 'wait', detail: 'list_stabilizing'});
  await page.waitForTimeout(330);
  assert.equal((await next()).status, 'advanced');
  assert.equal((await next()).status, 'wait');
  assert.deepEqual(await page.evaluate(() => mock.clicks), ['模拟课程 授课教师：示例乙　进行中']);
});

test('同一文档的异步细则：逐项回读、评语转义、重复调用不二次写入，不触发提交', async t => {
  const page = await course(t);
  const key = slotKey();
  await page.evaluate(key => { mock.key = key; }, key);
  const expression = draft('rubric', plan);
  const result = await complete(page, await start(page, 'rubric', expression, {key}));
  assert.deepEqual(result, {count: 10, total: 10, result: {status: 'done', count: 10}});
  assert.deepEqual(await invoke(page, 'rubric', expression), result);
  assert.deepEqual(await page.evaluate(() => mock.progress),
    Array.from({length: 10}, (_, i) => [i + 1, 10]));
  assert.deepEqual(await page.evaluate(() => mock.writes), [...plan.scores.map(String), plan.comment]);
  assert.deepEqual(await page.evaluate(() => mock.clicks), []);
});

for (const mode of ['cancel', 'navigate']) {
  test('异步细则首项后' + (mode === 'cancel' ? '取消' : '切换路由') + '：不再写入、不发布迟到结果', async t => {
    const page = await course(t);
    const key = slotKey();
    await page.evaluate(({mode, cleanup}) => {
      mock.afterWrite = () => {
        if (mode === 'cancel') Function(cleanup)();
        else mock.url.hash = '#/my-task/details/other';
      };
    }, {mode, cleanup: remove.replace('$key', key)});
    await start(page, 'rubric', draft('rubric', plan), {key});
    await page.waitForFunction(() => mock.writes.length && !window[Symbol.for('jizhicha.teaching.draft.inProgress')],
      null, {timeout: 3000});
    assert.deepEqual(await poll(page, key), mode === 'cancel' ? null : {});
    await cancel(page, key);
    assert.deepEqual(await page.evaluate(() => mock.writes), ['8']);
    assert.deepEqual(await page.evaluate(() => mock.clicks), []);
  });
}

test('过期与旧地址不建槽；异步抛错只返回 interrupted，不把异常原文发给原生', async t => {
  const page = await fixture(t, 'list');
  for (const opts of [{ttl: -1000}, {url: routes.grades}]) {
    const key = await start(page, 'rubric', advance, {...opts, ok: false});
    assert.equal(await poll(page, key), null);
  }
  assert.deepEqual(await invoke(page, 'rubric', "Promise.reject(new Error('fixture detail'))"),
    {result: {status: 'interrupted'}});
  assert.deepEqual(await invoke(page, 'grades', "'wait'"), {result: {status: 'wait'}});
  assert.deepEqual(await page.evaluate(() => mock.clicks), []);
});

test('无效进度不污染回读，旧 Promise 在取消后完成也不能覆盖新一轮的槽位', async t => {
  const page = await fixture(t, 'list');
  const key = await start(page, 'grades', 'new Promise(resolve => {' +
    'mock.finishOld = resolve; progress(2, 6); progress(0, 6); progress(7, 6);' +
    'progress(0.5, 6); progress(20, 1000); progress("3", 6); })');
  await page.waitForFunction(() => typeof mock.finishOld === 'function');
  assert.deepEqual(await poll(page, key), {count: 2, total: 6});
  await cancel(page, key);
  // 正常 key 是随机的。这里故意复用同一个键，验证保护来自槽位身份，而非恰好没有撞名。
  await start(page, 'rubric', 'new Promise(resolve => {mock.finishNew = resolve;})', {key});
  await page.waitForFunction(() => typeof mock.finishNew === 'function');
  await page.evaluate(() => mock.finishOld({status: 'done', count: 6}));
  assert.deepEqual(await poll(page, key), {});
  await page.evaluate(() => mock.finishNew('wait'));
  assert.deepEqual(await complete(page, key), {result: {status: 'wait'}});
});
