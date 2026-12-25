'use strict';

const {test, before, after} = require('node:test');
const assert = require('node:assert/strict');
const {existsSync, readFileSync} = require('node:fs');
const {join} = require('node:path');
const {chromium} = require(require.resolve('playwright', {
  paths: [__dirname, join(process.env.LOCALAPPDATA || '', 'CampusMap/test-tools')],
}));
const src = readFileSync(join(__dirname, '../android/app/src/main/assets/teaching_navigation.js'), 'utf8');
const home = ['#', 'home', 'homepage', 'main'].join('/');
let browser;

before(async () => {
  const executablePath = process.env.TEACHING_CHROMIUM;
  const edge = !executablePath && process.platform === 'win32' && !existsSync(chromium.executablePath());
  browser = await chromium.launch({headless: true, executablePath, channel: edge ? 'msedge' : undefined});
});
after(async () => browser?.close());

// 不访问站点。断网空白页使用实际 Chromium 的布局、可见性、CSS 选择器和命中测试。
async function fixture(t, width = 320) {
  const page = await browser.newPage({offline: true, serviceWorkers: 'block', viewport: {width, height: 800}});
  const requests = [];
  page.on('request', request => requests.push(request.resourceType()));
  t.after(async () => {
    try {
      assert.equal(page.url(), 'about:blank');
      assert.deepEqual(requests, []);
    } finally {
      await page.close();
    }
  });
  await page.evaluate(src => {
    window.run = Function('location', src + '\nreturn openTeachingSurvey();');
    window.taps = [];
    document.addEventListener('click', event => {
      event.preventDefault();
      taps.push(event.target.getAttribute('data-key'));
    }, true);
  }, src);
  return async (html, {route = home, origin = 'https://jpv2-2.mycospxk.com',
    pathname = '/wx/ver4.5.0/index.html'} = {}) => page.evaluate(({html, route, origin, pathname}) => {
    document.body.innerHTML = html;
    taps.length = 0;
    const status = run(new URL(origin + pathname + route));
    return [status, taps];
  }, {html, route, origin, pathname});
}

function card({key = 'target', root = 'tile Card_root-fresh extra', titleClass = 'title Card_title-new',
  contentClass = 'Card_content-other metadata', title = '本学期问卷', kind = '问卷类型：期末评价',
  subtitle = '<p class="Card_subTitle-next">问卷调研</p>', content = '<span>' + kind + '</span>',
  extra = '', attrs = ''} = {}) {
  return '<div data-key="' + key + '" class="' + root + '" ' + attrs + '>' +
    '<p class="' + titleClass + '">' + title + '</p>' +
    '<p class="' + contentClass + '">' + content + '</p>' + subtitle + extra + '</div>';
}

const wait = ['wait', []];
const manual = ['manual', []];
const opened = ['opened', ['target']];

test('新旧 CSS 散列、附加 token、副标题和元数据调序不影响唯一精确匹配', async t => {
  const run = await fixture(t);
  assert.deepEqual(await run(card({
    root: 'Card_root-_byRH', titleClass: 'Card_title-QkATy', contentClass: 'Card_content-3OFcX',
  })), opened);
  assert.deepEqual(await run(card({
    content: '<span>星期五</span><span>问卷类型 : <b>期末评价</b></span>',
    subtitle: '<p>课程评价说明</p><p class="Card_subTitle-next"><span>问卷调研</span></p>',
  }), {route: home + '/?v=2', pathname: '/wx/ver4.9.0/index.html'}), opened);
  assert.deepEqual(await run(card({
    content: '<span>问卷类型：</span><span>期末评价</span><span>进行中</span>',
  })), opened);
  assert.deepEqual(await run(card({key: 'other', kind: '问卷类型：期中评价'}) + card()), opened);
});

test('首页渲染未完成、提示和可交互的遮挡存在时，不触发任何卡片', async t => {
  const run = await fixture(t, 412);
  for (const pre of ['', '<div class="collegeItem">仍在切换</div>', '<div aria-busy="true">加载中</div>']) {
    assert.deepEqual(await run(pre ? pre + card() : ''), wait);
  }
  for (const extra of [
    '<div role="dialog">提示</div>',
    '<aside style="position:fixed;inset:0;background:white"></aside>',
    '<aside style="position:fixed;inset:0 70% 0 0"></aside>',
  ]) assert.deepEqual(await run(card() + extra), manual);
  assert.deepEqual(await run('<main style="padding-top:850px">' + card() + '</main>'), manual);
  assert.deepEqual(await run(card() + '<aside role="dialog" hidden>旧提示</aside>'), opened);
});

test('不同站点、不同路由和非入口文档均不点击', async t => {
  const run = await fixture(t);
  for (const options of [
    {origin: 'https://example.invalid'}, {route: '#/my-task/details/demo'},
    {route: home + '-other'}, {pathname: '/wx/not-the-entry.html'},
  ]) assert.deepEqual(await run(card(), options), manual);
});

test('两张可见期末卡片，包括第二张禁用或仍缺标题时，交回本人；隐藏旧卡不干扰', async t => {
  const run = await fixture(t);
  for (const more of [{}, {attrs: 'aria-disabled="true"'}, {title: ''}]) {
    assert.deepEqual(await run(card() + card({key: 'other', ...more})), manual);
  }
  assert.deepEqual(await run(card({key: 'hidden', attrs: 'hidden'}) + card()), opened);
  assert.deepEqual(await run('<div aria-hidden="true">' + card() + '</div>'), wait);
});

test('类名相似、章节缺失、隐藏标签、重复或矛盾的类型字段均不猜测', async t => {
  const run = await fixture(t);
  for (const options of [
    {root: 'OtherCard_root-fake'}, {root: 'Card_root-'}, {titleClass: 'OtherCard_title-fake'},
    {contentClass: 'OtherCard_content-fake'}, {kind: '问卷类型：期中评价'},
    {kind: '问卷类型：期末评价（练习）'}, {title: ''}, {title: '问卷调研', subtitle: ''},
    {subtitle: '<p>问卷调研说明</p>'}, {subtitle: '<p hidden>问卷调研</p>'},
    {content: '<span style="opacity:0">问卷类型：期末评价</span>'},
    {extra: '<p class="Card_title-duplicate">第二个标题</p>'},
    {content: '<span>问卷类型：期末评价</span><span>问卷类型：期中评价</span>'},
  ]) assert.deepEqual(await run(card(options)), wait, JSON.stringify(options));
});

test('禁用、只读、已完成、尚未开放和含嵌套交互控件的卡片一律不打开', async t => {
  const run = await fixture(t);
  for (const attrs of ['disabled', 'inert', 'aria-disabled="true"', 'aria-readonly="true"', 'style="pointer-events:none"']) {
    assert.deepEqual(await run(card({attrs})), manual, attrs);
  }
  for (const title of ['已完成', '已提交', '已结束', '已截止', '已过期', '未开始', '确认并提交']) {
    assert.deepEqual(await run(card({title})), manual, title);
  }
  assert.deepEqual(await run(card({root: 'Card_root-new Card_disabled-future'})), manual);
  assert.deepEqual(await run(card({extra: '<button>继续填写</button>'})), manual);
  assert.deepEqual(await run('<form>' + card() + '</form>'), manual);
});
