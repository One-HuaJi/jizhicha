'use strict';
const assert = require('node:assert/strict');
const {readFileSync} = require('node:fs');
const {join} = require('node:path');
const {test} = require('node:test');
const {Script} = require('node:vm');
const source = readFileSync(join(__dirname, '../android/app/src/main/assets/teaching_login.js'), 'utf8');
const site = 'https://jpv2-2.mycospxk.com';
const path = '/wx/ver4.5.0/index.html';
const homepage = ['', 'home', 'homepage', 'main'].join('/');
const mock = {username: 'sample', password: ' A#"\'\\字!9</script> '};
function fixture() {
  const changes = [], writes = [];
  class Element {
    constructor(classes = '', innerText = '', ...children) {
      this.tagName = 'DIV';
      this.classList = classes.split(' ').filter(Boolean);
      this.innerText = innerText;
      this.setChildren(...children);
    }
    setChildren(...children) {
      this.children = children;
      children.forEach(child => child.parentElement = this);
    }
    querySelectorAll(selector) {
      const matches = node => {
        if (selector === 'input') return node.tagName === 'INPUT';
        if (selector === 'button[type="submit"]') return node.tagName === 'BUTTON' && node.type === 'submit';
        if (selector.startsWith('.')) return node.classList.includes(selector.slice(1));
        const prefix = selector.match(/^\[class\*="([^"]+)"\]$/);
        assert.ok(prefix, selector);
        return node.classList.some(c => c.includes(prefix[1]));
      };
      return this.children.flatMap(child => [
        ...(matches(child) ? [child] : []), ...child.querySelectorAll(selector),
      ]);
    }
    closest(selector) {
      for (let el = this; el; el = el.parentElement) {
        if (selector.includes('[hidden]') && el.hidden) return el;
        if (selector.includes('[aria-disabled="true"]') && el.getAttribute('aria-disabled') === 'true') return el;
        if (selector.includes('button') && /^(A|BUTTON|LABEL)$/.test(el.tagName)) return el;
      }
      return null;
    }
    getBoundingClientRect() { return {width: 100, height: 32}; }
    getAttribute() { return null; }
    click() { throw new Error('unexpected click'); }
  }
  class Input extends Element {
    constructor(type, label) {
      super();
      this.tagName = 'INPUT';
      this.type = type;
      this.label = label;
      this.maxLength = -1;
    }
    getAttribute(k) { return k === 'placeholder' ? this.label : null; }
    get value() { throw new Error('must not read account fields'); }
    set value(v) {
      if (this.label === '搜索学校') this.query = v;
      else writes.push([this.type, v]);
    }
    dispatchEvent(e) {
      assert.equal(e.bubbles, true);
      changes.push(this.type + ':' + e.type);
    }
  }
  const user = new Input('text', '学号 / 工号');
  const pass = new Input('password', '登录密码');
  const inputs = [user, pass];
  const window = {};
  window.top = window;
  const body = new Element('', '湖南科技学院\n账号密码登录');
  body.children = inputs;
  const document = {body, querySelectorAll: selector => body.querySelectorAll(selector)};
  const hash = '#/user/login?redirect=' + homepage;
  const location = {origin: site, pathname: path, hash, href: site + path + hash};
  const context = {
    location, document, window, HTMLInputElement: Input, URL, Event, setTimeout: fn => fn(),
    getComputedStyle: () => ({visibility:'visible', opacity:'1', display:'block'}),
  };
  const {invoke, prepare} = new Script('(() => {' + source +
    '\nreturn {invoke: fillTeachingLogin, prepare: prepareTeachingSchool};})()')
    .runInNewContext(context, {timeout:1000});
  return {context, user, pass, inputs, changes, writes, invoke, prepare, Input, Element};
}

test('stale login DOM on home cannot receive credentials', async () => {
  const f = portal({initial: '湖南科技学院'});
  f.context.location.hash = '#' + homepage + '?redirect=/user/login';
  assert.equal(await f.prepare(() => true), 'page');
  assert.equal(f.invoke(mock), 'page');
  assert.deepEqual(f.writes, []);
  assert.deepEqual(f.steps, []);
});

test('login route before rendering waits without filling', async () => {
  const f = fixture(), body = f.context.document.body;
  f.context.document.body = null;
  f.context.setTimeout = fn => {
    f.context.document.body = body;
    fn();
  };
  assert.equal(await f.prepare(() => true, true), 'ready');
  assert.deepEqual(f.writes, []);
});

test('写入前重置 React 跟踪器，保留特殊字符并逐栏冒泡 input 和 change', () => {
  const f = fixture();
  const resets = [];
  for (const el of f.inputs) {
    el._valueTracker = {setValue: value => resets.push([el.type, value, f.writes.length])};
  }
  assert.equal(f.invoke(), 'ready');
  assert.deepEqual(f.writes, []);
  assert.deepEqual(resets, []);
  assert.equal(f.invoke(mock), 'filled');
  assert.deepEqual(resets, [['text', '', 0], ['password', '', 1]]);
  assert.deepEqual(f.writes, [['text', mock.username], ['password', mock.password]]);
  assert.deepEqual(f.changes, ['text:input', 'text:change', 'password:input', 'password:change']);
});

test('切换来源、学校、页面、表单目标及框架后，第二次校验拒绝填入', () => {
  for (const change of [
    f => f.context.location.origin += '.invalid',
    f => f.context.location.pathname = '/wx/other/index.html',
    f => f.context.window.top = {},
    f => f.context.document.body.innerText = '其他学校 登录',
    f => f.context.document.body.innerText += ' 选择教师课程等级 确认并提交',
    f => f.context.document.body.innerText += ' 重置密码',
    f => f.pass.form = f.user.form = {action:'https://example.invalid/'},
    f => f.pass.hidden = true,
    f => f.inputs.push(new f.Input('password','第二个密码')),
    f => f.inputs.push(new f.Input('text','账号')),
    f => f.user.label = '短信验证码',
    f => f.pass.readOnly = true,
    f => f.pass.maxLength = 2,
  ]) {
    const f = fixture();
    assert.equal(f.invoke(), 'ready');
    change(f);
    assert.ok(['page','school','fields'].includes(f.invoke(mock)));
    assert.deepEqual(f.writes, []);
    assert.deepEqual(f.changes, []);
  }
});

test('学校显示在只读选择框时只接受指定学校，不接触登录栏原有内容', () => {
  const f = fixture();
  const school = new f.Input('text', '选择学校');
  school.readOnly = true;
  let selected = '其他学校';
  Object.defineProperty(school, 'value', {get() {return selected;}});
  f.inputs.push(school);
  assert.equal(f.invoke(mock), 'school');
  assert.deepEqual(f.writes, []);
  selected = '湖南科技学院';
  assert.equal(f.invoke(mock), 'filled');
});

function portal({initial = '选择学校', multi = true, options = ['湖南科技学院附中', '湖南科技学院']} = {}) {
  const f = fixture();
  const {Element, Input, user, pass, context} = f;
  const steps = [];
  user.label = '输入用户账号';
  pass.label = '输入登录密码';
  const label = new Element('Login_college-2C8py', initial);
  label.tagName = 'SPAN';
  const row = new Element('am-list-item collegeItem', '学校', label);
  const search = new Input('text', '搜索学校');
  Object.defineProperty(search, 'value', {get() { return this.query || ''; }});
  const box = new Element('CollegeSelect_inputBack-1W5SL', '输入学校名称搜索');
  const list = new Element('CollegeSelect_list-2htjD');
  const panel = new Element('Login_collegeModal-Xajny', '', box, list);
  const title = new Element('Login_login_two_password_title-ec6wd', '账号密码登录');
  const mode = new Element('Login_login_two_password-PLaHR', '', title);
  const sso = new Element('Login_login_two_unity-3ruuR', '统一身份认证登录');
  const login = new Element('Login_submit-dQNvR', '登录');
  const slider = new Element('Login_sliderVerify-2JSwO', '滑动验证');
  const fields = new Element('Login_inputContainer-3tC1C', '', row, user, pass);
  const root = new Element('Login_root-2TZrk', '', fields, slider, login, panel);
  context.document.body.setChildren(root);
  context.document.body.innerText = '学校\n选择学校\n账号\n密码\n登录\n忘记密码';
  let remaining = -1;
  row.click = () => {
    steps.push('打开选校');
    panel.classList.push('Login_show-3MZSS');
  };
  box.click = () => {
    steps.push('激活搜索');
    box.setChildren(search);
  };
  search.dispatchEvent = event => {
    assert.equal(event.type, 'input');
    assert.equal(event.bubbles, true);
    steps.push('搜索：' + search.query);
    remaining = 6;
  };
  context.setTimeout = fn => {
    if (remaining > 0 && --remaining === 0) {
      list.setChildren(...options.map(name => {
        const result = new Element('am-list-item', name);
        result.click = () => {
          steps.push('选择：' + name);
          label.innerText = name;
          panel.classList.pop();
          if (multi) fields.setChildren(row, sso, mode);
        };
        return result;
      }));
    }
    fn();
  };
  mode.click = () => {
    steps.push('账号密码登录');
    fields.setChildren(row, user, pass);
  };
  for (const el of [sso, login, slider]) {
    el.click = () => { steps.push('禁止操作'); throw new Error(); };
  }
  return {...f, steps, root, label, row, search, box, list, panel, title, mode, sso, login, fields};
}

test('当前版空校名：只点选精确学校和账号密码模式，等待搜索渲染，不登录或验证', async () => {
  const f = portal();
  assert.equal(f.invoke(mock), 'school');
  assert.deepEqual(f.steps, []);
  assert.equal(await f.prepare(() => true), 'ready');
  const expected = ['打开选校', '激活搜索', '搜索：湖南科技学院', '选择：湖南科技学院', '账号密码登录'];
  assert.deepEqual(f.steps, expected);
  assert.deepEqual(f.writes, []);
  assert.deepEqual(f.changes, []);
  assert.equal(await f.prepare(() => true), 'ready');
  assert.deepEqual(f.steps, expected);
  assert.equal(f.invoke(mock), 'filled');
  assert.deepEqual(f.writes, [['text', mock.username], ['password', mock.password]]);
  assert.deepEqual(f.changes, ['text:input', 'text:change', 'password:input', 'password:change']);
});

test('普通登录页只选一次学校；已选学校和已打开搜索不额外点击', async () => {
  const f = portal({multi: false});
  f.row.click();
  f.box.click();
  assert.equal(await f.prepare(() => true), 'ready');
  assert.deepEqual(f.steps, ['打开选校', '激活搜索', '搜索：湖南科技学院', '选择：湖南科技学院']);
  const ready = portal({initial: '湖南科技学院'});
  assert.equal(await ready.prepare(() => true), 'ready');
  assert.deepEqual(ready.steps, []);
  ready.fields.setChildren(ready.row, ready.sso, ready.mode);
  assert.equal(ready.invoke(), 'fields');
  assert.equal(await ready.prepare(() => true), 'ready');
  assert.deepEqual(ready.steps, ['账号密码登录']);
});

test('手选其他学校、部分命中、重名、手动搜索或选校框未关闭均不填入', async () => {
  for (const options of [[], ['湖南科技学院附中'], ['湖南科技学院', '湖南科技学院']]) {
    const f = portal({options});
    assert.equal(await f.prepare(() => true), 'school');
    assert.deepEqual(f.steps, ['打开选校', '激活搜索', '搜索：湖南科技学院']);
    assert.equal(f.invoke(mock), 'school');
    assert.deepEqual(f.writes, []);
  }
  const other = portal({initial: '其他学校'});
  other.context.document.body.innerText += '\n湖南科技学院';
  assert.equal(await other.prepare(() => true), 'school');
  assert.equal(other.invoke(mock), 'school');
  assert.deepEqual(other.steps, []);
  const manual = portal();
  manual.row.click();
  manual.box.click();
  manual.search.query = '其他';
  assert.equal(await manual.prepare(() => true), 'school');
  assert.deepEqual(manual.steps, ['打开选校', '激活搜索']);
  const modal = portal({initial: '湖南科技学院'});
  modal.row.click();
  assert.equal(modal.invoke(mock), 'school');
  assert.equal(await modal.prepare(() => true), 'school');
  assert.deepEqual(modal.steps, ['打开选校']);
});

test('等待中取消、换校或切页立即停止；不同登录方式的文字不能冒充账号密码控件', async () => {
  for (const reason of ['cancel', 'school', 'page']) {
    const f = portal();
    let active = true;
    const tick = f.context.setTimeout;
    f.context.setTimeout = fn => {
      if (f.steps.length === 3) {
        if (reason === 'cancel') active = false;
        if (reason === 'school') f.label.innerText = '其他学校';
        if (reason === 'page') f.context.location.origin = 'https://example.invalid';
      }
      tick(fn);
    };
    assert.equal(await f.prepare(() => active), reason === 'school' ? 'school' : 'page');
    assert.equal(f.steps.length, 3);
    assert.deepEqual(f.writes, []);
  }
  const f = portal();
  f.title.innerText = '统一身份认证登录';
  assert.equal(await f.prepare(() => true), 'fields');
  assert.equal(f.steps.at(-1), '选择：湖南科技学院');
  assert.deepEqual(f.writes, []);
});

test('仅放行同一 HTTPS 站点的标准入口和三段数字版本目录', async () => {
  for (const pathname of ['/wx/index.html', '/wx/ver4.5.0/index.html', '/wx/ver14.10.120/index.html']) {
    const f = portal({initial: '湖南科技学院'});
    f.context.location.pathname = pathname;
    assert.equal(f.invoke(), 'ready');
  }
  for (const pathname of ['/wx/', '/wx/other/index.html', '/wx/ver4.5/index.html',
    '/wx/ver4x5x0/index.html', '/wx/ver4.5.0/index.html/extra', '/wx/ver4.5.0//index.html']) {
    const f = portal();
    f.context.location.pathname = pathname;
    assert.equal(await f.prepare(() => true), 'page');
    assert.equal(f.invoke(mock), 'page');
    assert.deepEqual(f.steps, []);
  }
});
