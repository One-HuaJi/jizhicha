'use strict';

const assert = require('node:assert/strict');
const {existsSync, readFileSync} = require('node:fs');
const {join} = require('node:path');
const {test, before, after} = require('node:test');
const {chromium} = require(require.resolve('playwright', {
  paths: [__dirname, join(process.env.LOCALAPPDATA || '', 'CampusMap/test-tools')],
}));
const source = readFileSync(join(__dirname, '../android/app/src/main/assets/teaching_rubric.js'), 'utf8');
const maxima = [10, 5, 10, 5, 10, 5, 10, 5, 10, 5, 10, 5, 5, 5];
const descriptor = {course: '示例课程', teacher: '示例教师', maxima};
const plan = score => ({
  ...descriptor, score, scores: maxima.map((n, i) => n - Number(i < 100 - score)),
  comment: '讲解清楚', fullScoreReason: score === 100 ? '课程准备充分' : '',
});
let browser;
before(async () => {
  const executablePath = process.env.TEACHING_CHROMIUM;
  const useEdge = !executablePath && process.platform === 'win32' && !existsSync(chromium.executablePath());
  browser = await chromium.launch({headless: true, executablePath, channel: useEdge ? 'msedge' : undefined});
});
after(async () => { await browser?.close(); });

// 全程离线的 about:blank，仅给函数传入模拟地址。没有页面脚本、平台请求或登录。
async function fixture(t, score = 89, avatar = false) {
  const page = await browser.newPage({offline: true, serviceWorkers: 'block'});
  const requests = [];
  page.on('request', r => requests.push(r.resourceType()));
  t.after(async () => {
    assert.deepEqual(requests, []);
    assert.deepEqual(await page.evaluate(() => window.forbidden), []);
    await page.close();
  });
  await page.evaluate(({source, maxima, score, avatar, expected}) => {
    window.expected = expected;
    const addr = new URL('https://jpv2-2.mycospxk.com/wx/ver4.5.0/index.html#/my-task/answer-final-evaluate?demo=1');
    window.addr = addr;
    window.running = true;
    window.forbidden = [];
    window.writes = [];
    for (const kind of ['click', 'submit', 'keydown', 'pointerdown']) {
      document.addEventListener(kind, event => {
        event.preventDefault();
        if (kind === 'click' && window.clicks) clicks.push(event.target.id || event.target.innerText);
        else forbidden.push(kind);
      }, true);
    }
    const field = (max, i) => '<div class="index_subjectItem-2FY7j"><div class="index_sliderBox-LEUv6">' +
        '<div class="index_container-1i9yQ index_initState-lPvof">' +
        '<div class="index_silderTips-2uY54"><span>0</span><span>' + max + '</span></div>' +
        '<div class="index_sliderToolTip-1dwZ-">0</div></div>' +
        '<div class="index_sliderInput-1nsTC"><input type="number" min="0" max="' + max + '" id="i' + i + '"></div></div></div>';
    const tab = avatar
      ? '<div class="TaskMainContent_headerImgDiv-2ZUwS"><div class="TaskMainContent_active-13OAo">头像</div><p>示例教师</p></div>'
      : '<span class="TaskMainContent_active-13OAo">示例教师</span>';
    document.body.innerHTML =
      '<div class="TaskMainContent_main-1kn0G"><div class="TaskMainContent_course_name_inner-2iB7N">示例<br>课程<br></div>' +
      '<div class="TaskMainContent_subTab-9p4BZ"><span>其他教师</span>' + tab + '</div>' +
      '<div class="TaskMainContent_liveScore-3jq3i"><span id="total">0分</span><span>' +
      (score === 89 ? '[75,90)' : '[90,100]') + '</span></div>' + maxima.map(field).join('') +
      '<div class="index_subjectItem-2FY7j"><span id="length" class="index_numCount-a5Sor">输入字 0/300</span>' +
      '<textarea id="comment" class="index_UEditoTextarea-3MlcS" placeholder="请输入您的回答"></textarea></div>' +
      '<button>保存</button><button id="submit">提交</button><button>下一题</button><button>确认并提交</button></div>';
    window.reasonDialog = () => document.body.insertAdjacentHTML('beforeend',
      '<div class="index_reason_modal-2Jr6u am-modal-wrap"><div role="dialog">' +
      '<div class="index_reason_title_wrap-1jtnI">您对该教师的评价较高，请填写原因，字数大于等于4字：</div>' +
      '<textarea placeholder="请填写原因" id="reason"></textarea><button>确定</button></div></div>');
    document.addEventListener('input', event => {
      const node = event.target;
      writes.push(node.id);
      if (window.noEcho) return;
      if (node.type === 'number') {
        const box = node.closest('.index_sliderBox-LEUv6');
        box.querySelector('.index_container-1i9yQ').classList.remove('index_initState-lPvof');
        box.querySelector('.index_sliderToolTip-1dwZ-').textContent = node.value;
        const total = Array.from(document.querySelectorAll('input')).reduce((n, f) => n + Number(f.value), 0);
        document.getElementById('total').textContent = total + '分';
      } else if (node.id === 'comment') {
        const counter = document.getElementById('length');
        counter.textContent = '输入字 ' + node.value.length + '/' + counter.textContent.split('/').pop();
      }
      window.afterWrite?.(node);
    });
    window.ui = new Function('location', source +
      '\nreturn {read:readTeachingRubric, apply:applyTeachingRubric, submit:submitTeachingRubric, advance:advanceTeachingRubric};')(addr);
    window.applyPlan = p => ui.apply(p, () => running);
  }, {source, maxima, score, avatar, expected: plan(score)});
  return page;
}

test('交错题型与头像标签：按可见顺序读上限和教师，填完回读，重试不重复写', async t => {
  const page = await fixture(t, 89, true);
  await page.evaluate(() => {
    window.changes = [];
    window.resets = [];
    document.addEventListener('change', e => changes.push(e.target.id));
    for (const node of document.querySelectorAll('input,textarea')) {
      node._valueTracker = {setValue: value => resets.push([node.id, node.value, value])};
    }
  });
  assert.deepEqual(await page.evaluate(() => ui.read()), {...descriptor, excellent: false});
  for (let i = 0; i < 2; i++) {
    assert.deepEqual(await page.evaluate(p => applyPlan(p), plan(89)), {status: 'done', count: 14});
  }
  assert.deepEqual(await page.evaluate(() => writes), [...maxima.map((_, i) => 'i' + i), 'comment']);
  assert.deepEqual(await page.evaluate(() => changes), await page.evaluate(() => writes));
  assert.deepEqual(await page.evaluate(() => resets), await page.evaluate(() => writes.map(id => [id, '', ''])));
  assert.deepEqual(await page.evaluate(() => Array.from(document.querySelectorAll('input'), n => Number(n.value))), plan(89).scores);
  assert.equal(await page.evaluate(() => document.querySelector('#comment').value), plan(89).comment);
});

test('重建后按完整类名前缀识别答卷、满分理由和教师标签，不误认其他组件', async t => {
  const page = await fixture(t, 100, true);
  assert.equal((await page.evaluate(p => applyPlan(p), plan(100))).status, 'reason_pending');
  await page.evaluate(() => {
    reasonDialog();
    for (const node of document.querySelectorAll('[class]')) {
      node.className = 'sample ' + node.className.replace(/((?:TaskMainContent|index)_\w+-)\S+/g, '$1demo');
    }
    document.body.insertAdjacentHTML('afterbegin', '<div class="OtherTaskMainContent_main-demo">占位</div>');
    const tabs = document.querySelector('.TaskMainContent_subTab-demo');
    tabs.firstElementChild.id = 'next';
    tabs.firstElementChild.className = 'OtherTaskMainContent_active-demo';
    tabs.lastElementChild.insertAdjacentHTML('beforeend', '<i class="OtherTaskMainContent_complete_icon-demo"></i>');
    const input = document.querySelector('#i0');
    input.className = input.parentElement.className;
    input.parentElement.className = 'Otherindex_sliderInput-demo';
    document.querySelector('.index_sliderToolTip-demo').className = 'index_currentValue-demo';
  });
  assert.deepEqual(await page.evaluate(() => ui.read()), {...descriptor, excellent: true});
  assert.deepEqual(await page.evaluate(p => applyPlan(p), plan(100)), {status: 'done', count: 14});
  assert.deepEqual(await page.evaluate(async () => {
    window.clicks = [];
    document.querySelector('.am-modal-wrap button').onclick = () => {
      document.querySelector('.am-modal-wrap').remove();
      document.querySelector('.TaskMainContent_headerImgDiv-demo').insertAdjacentHTML('beforeend',
        '<i class="sample TaskMainContent_complete_icon-demo"></i>');
    };
    const submit = await ui.submit(() => running, expected);
    await new Promise(resolve => setTimeout(resolve, 850)); // 先等平台可能迟到的成功弹窗
    return {submit, advance: ui.advance(), clicks};
  }), {submit: {status: 'submitted_current'}, advance: {status: 'advanced'}, clicks: ['确定', 'next']});
});

test('满分只填当前页；不打开理由弹窗，不在其他题未填写时越过弹窗写入', async t => {
  const page = await fixture(t, 100);
  await page.evaluate(() => reasonDialog());
  assert.equal((await page.evaluate(p => applyPlan(p), plan(100))).status, 'changed');
  assert.deepEqual(await page.evaluate(() => writes), []);
  await page.evaluate(() => document.querySelector('.am-modal-wrap').remove());
  assert.deepEqual(await page.evaluate(p => applyPlan(p), plan(100)), {status: 'reason_pending', count: 14});
  assert.equal(await page.evaluate(() => document.querySelector('#reason') === null), true);
  await page.evaluate(() => reasonDialog());
  assert.deepEqual(await page.evaluate(p => applyPlan(p), plan(100)), {status: 'done', count: 14});
  assert.equal(await page.evaluate(() => document.querySelector('#reason').value), plan(100).fullScoreReason);
  assert.equal(await page.evaluate(() => writes.filter(id => id === 'reason').length), 1);
  assert.equal((await page.evaluate(p => applyPlan(p), {...plan(100), fullScoreReason: '不同的评价内容'})).status, 'changed');
});

test('先查全卷：教师、课程、题序、分数、区间、评语或末题有冲突时零写入', async t => {
  const page = await fixture(t);
  for (const data of [
    {...plan(89), course: '另一门'}, {...plan(89), teacher: '另一位'},
    {...plan(89), maxima: maxima.toReversed()}, {...plan(89), scores: maxima},
    {...plan(89), comment: ' '}, {...plan(89), comment: '字'.repeat(301)},
    {...plan(89), fullScoreReason: '不应填写'}, plan(99), plan(100),
  ]) assert.notEqual((await page.evaluate(p => applyPlan(p), data)).status, 'done');
  await page.evaluate(() => { document.querySelector('#i13').value = '1'; });
  assert.equal((await page.evaluate(p => applyPlan(p), plan(89))).status, 'changed');
  await page.evaluate(() => {
    document.querySelector('#i13').value = '';
    document.querySelector('#comment').value = '已编辑';
  });
  assert.equal((await page.evaluate(p => applyPlan(p), plan(89))).status, 'changed');
  assert.deepEqual(await page.evaluate(() => writes), []);
});

test('不在错误路径、来源、隐藏页面、重复教师、只读问卷、未知题型及验证弹窗中填表', async t => {
  const page = await fixture(t);
  const rejects = await page.evaluate(async p => {
    const addr0 = addr.href, markup = document.body.innerHTML;
    const actions = [
      () => { addr.hostname = 'example.invalid'; },
      () => { addr.protocol = 'http:'; },
      () => { addr.pathname = '/wx/abc/index.html'; },
      () => { addr.hash = '#/my-task/answer-final-evaluate-other'; },
      () => { document.body.hidden = true; },
      () => { document.querySelector('#i13').readOnly = true; },
      () => { document.querySelector('#i1').disabled = true; },
      () => { document.querySelector('#i5').max = '10'; },
      () => { document.querySelector('#i5').type = 'password'; },
      () => { document.querySelector('.index_silderTips-2uY54').lastElementChild.textContent = '5'; },
      () => { document.querySelector('#i0').insertAdjacentHTML('afterend', '<span class="index_maxValue-demo">5</span>'); },
      () => { document.querySelector('.TaskMainContent_subTab-9p4BZ').firstElementChild.className = 'TaskMainContent_active-13OAo'; },
      () => { document.body.insertAdjacentHTML('beforeend', '<div role="dialog">答卷提示</div>'); },
      () => { document.body.insertAdjacentHTML('beforeend', '<div class="captcha">验证</div>'); },
    ];
    for (const change of actions) {
      change();
      if (ui.read() !== null || (await applyPlan(p)).status === 'done' || writes.length) return false;
      addr.href = addr0;
      document.body.hidden = false;
      document.body.innerHTML = markup;
    }
    addr.pathname = '/wx/index.html';
    addr.hash = '#/my-task/details/term/id';
    return ui.read();
  }, plan(89));
  assert.deepEqual(rejects, {...descriptor, excellent: false});
});

test('失效信号立刻停止，恢复后只补空题，99 分不触发理由操作', async t => {
  const page = await fixture(t, 99);
  await page.evaluate(() => { window.afterWrite = () => { window.running = false; }; });
  assert.equal((await page.evaluate(p => applyPlan(p), plan(99))).status, 'interrupted');
  assert.deepEqual(await page.evaluate(() => writes), ['i0']);
  await page.evaluate(() => { window.afterWrite = null; window.running = true; });
  assert.deepEqual(await page.evaluate(p => applyPlan(p), plan(99)), {status: 'done', count: 14});
  assert.equal(await page.evaluate(() => writes.length), 15);
});

test('表单未回显或中途换教师立即停止，不把只写了输入框当成成功', async t => {
  const page = await fixture(t);
  await page.evaluate(() => { window.noEcho = true; });
  assert.equal((await page.evaluate(p => applyPlan(p), plan(89))).status, 'changed');
  assert.deepEqual(await page.evaluate(() => writes), ['i0']);
  await page.evaluate(() => {
    document.querySelector('#i0').value = '';
    window.noEcho = false;
    window.afterWrite = () => { document.querySelector('.TaskMainContent_active-13OAo').textContent = '另一位'; };
  });
  assert.equal((await page.evaluate(p => applyPlan(p), plan(89))).status, 'changed');
  assert.deepEqual(await page.evaluate(() => writes), ['i0', 'i0']);
});

test('进度只回传已核对的题数；取消释放锁、重复启动不写入，恢复时验证已有题', async t => {
  const page = await fixture(t);
  const result = await page.evaluate(async p => {
    const updates = [];
    const work = ui.apply(p, () => running, (...nums) => {
      updates.push(nums);
      if (nums[0] === 2) window.running = false;
    });
    const duplicate = await applyPlan(p);
    const first = await work;
    const partial = writes.slice();
    window.running = true;
    const resumed = await ui.apply(p, () => running, (...nums) => updates.push(nums));
    return {updates, duplicate, first, partial, resumed, writes};
  }, plan(89));
  assert.deepEqual(result.duplicate, {status: 'blocked', count: 0});
  assert.deepEqual(result.first, {status: 'interrupted', count: 2});
  assert.deepEqual(result.partial, ['i0', 'i1']);
  assert.deepEqual(result.resumed, {status: 'done', count: 14});
  assert.deepEqual(result.updates, [[1, 14], [2, 14], ...maxima.map((_, i) => [i + 1, 14])]);
  assert.deepEqual(result.writes, [...maxima.map((_, i) => 'i' + i), 'comment']);
});

test('回显前出现验证页立即停止，不发送该题进度', async t => {
  const page = await fixture(t);
  const result = await page.evaluate(async p => {
    const updates = [];
    window.afterWrite = () => document.body.insertAdjacentHTML('beforeend', '<div class="captcha">验证</div>');
    return {result: await ui.apply(p, () => running, (...nums) => updates.push(nums)), updates, writes};
  }, plan(89));
  assert.deepEqual(result, {result: {status: 'blocked', count: 0}, updates: [], writes: ['i0']});
});

test('提交后直接换教师：只点最内层可用入口，忽略隐藏和禁用项', async t => {
  const page = await fixture(t);
  assert.equal((await page.evaluate(() => applyPlan(expected))).status, 'done');
  const result = await page.evaluate(async () => {
    window.clicks = [];
    document.querySelector('#submit').outerHTML =
      '<button hidden>提交评价</button><button disabled>提交</button><div><div id="next"> 保存并 下一位 </div></div>';
    document.querySelector('#next').onclick = () => {
      const old = document.querySelector('.TaskMainContent_active-13OAo');
      old.previousElementSibling.className = old.className;
      old.className = '';
      old.innerHTML += '<i class="TaskMainContent_complete_icon-Cj6hd"></i>';
    };
    return {result: await ui.submit(() => running, expected), clicks};
  });
  assert.deepEqual(result, {result: {status: 'next'}, clicks: ['next']});
});

test('antd-mobile 弹窗只点最内层确认，不点取消、背景确认或重复点击', async t => {
  const page = await fixture(t);
  assert.equal((await page.evaluate(() => applyPlan(expected))).status, 'done');
  for (const ok of [
    '<a id="ok"> 确 定 </a>', '<div id="ok">确认</div>',
    '<a><div><span id="ok">确认提交</span></div></a>',
    '<a id="ok"><span style="pointer-events:none">确 定</span></a>',
  ]) {
    const result = await page.evaluate(async ok => {
      window.clicks = [];
      addr.hash = '#/my-task/answer-final-evaluate?demo=' + encodeURIComponent(ok);
      document.querySelector('#submit').onclick = () => {
        document.body.insertAdjacentHTML('beforeend', '<div>确定</div>' +
          '<div class="am-modal-wrap"><div role="dialog"><a>取消</a><div>' + ok + '</div></div></div>');
        document.querySelector('#ok').onclick = () => setTimeout(() => {
          document.querySelector('.am-modal-wrap').remove();
          addr.hash = '#/my-task/details/term/demo';
        }, 120);
      };
      return {result: await ui.submit(() => running, expected), clicks};
    }, ok);
    assert.deepEqual(result, {result: {status: 'next'}, clicks: ['submit', 'ok']});
  }
});

test('提交与弹窗确认支持独立 span；等待加载态结束，不绕过禁用的内层文案', async t => {
  const page = await fixture(t);
  const result = await page.evaluate(async () => {
    await applyPlan(expected);
    window.clicks = [];
    document.querySelector('#submit').outerHTML = '<span id="submit">提交评价</span>';
    document.querySelector('#submit').onclick = () => {
      document.body.insertAdjacentHTML('beforeend', '<div class="adm-dialog">请确认提交评价' +
        '<div><span aria-disabled="true" style="pointer-events:none">确定</span></div>' +
        '<div id="approve" aria-busy="true"><span style="pointer-events:none">确认提交</span></div></div>');
      const approve = document.querySelector('#approve');
      setTimeout(() => {
        approve.removeAttribute('aria-busy');
        approve.onclick = () => { addr.hash = '#/my-task/details/term/demo'; };
      }, 120);
    };
    return {result: await ui.submit(() => running, expected), clicks};
  });
  assert.deepEqual(result, {result: {status: 'next'}, clicks: ['submit', 'approve']});
});

test('满分提交打开理由弹窗，补写后只点弹窗确认，回读原教师已完成', async t => {
  const page = await fixture(t, 100, true);
  assert.equal((await page.evaluate(p => applyPlan(p), plan(100))).status, 'reason_pending');
  await page.evaluate(() => {
    window.clicks = [];
    document.querySelector('#submit').onclick = () => {
      reasonDialog();
      document.querySelector('.am-modal-wrap button').onclick = () => {
        // 理由框退场时下一层确认框已挂载；等动画结束再确认。
        setTimeout(() => document.querySelector('.am-modal-wrap').remove(), 100);
        document.body.insertAdjacentHTML('beforeend',
          '<div class="adm-dialog"><a>取消</a><a><span id="ok">确认提交</span></a></div>');
        document.querySelector('#ok').onclick = () => {
          document.querySelector('.adm-dialog').remove();
          document.querySelector('.TaskMainContent_headerImgDiv-2ZUwS').insertAdjacentHTML('beforeend',
            '<i class="TaskMainContent_complete_icon-Cj6hd"></i>');
        };
      };
    };
  });
  assert.deepEqual(await page.evaluate(() => ui.submit(() => running, expected)), {status: 'reason_pending'});
  assert.deepEqual(await page.evaluate(() => clicks), ['submit']);
  assert.equal((await page.evaluate(p => applyPlan(p), plan(100))).status, 'done');
  assert.equal(await page.evaluate(() => document.querySelector('#reason').value), plan(100).fullScoreReason);
  assert.deepEqual(await page.evaluate(() => ui.submit(() => running, expected)), {status: 'submitted_current'});
  assert.deepEqual(await page.evaluate(() => clicks), ['submit', '确定', 'ok']);
});

test('满分理由文本框延迟可见时不提前消耗唯一一次补填机会', async t => {
  const page = await fixture(t, 100);
  const result = await page.evaluate(async () => {
    window.clicks = [];
    await applyPlan(expected);
    document.querySelector('#submit').onclick = () => {
      reasonDialog();
      const field = document.querySelector('#reason');
      field.hidden = true;
      setTimeout(() => { field.hidden = false; }, 120);
    };
    const first = await ui.submit(() => running, expected);
    const followup = await applyPlan(expected);
    return {first, followup, reason: document.querySelector('#reason').value, clicks};
  });
  assert.deepEqual(result, {
    first: {status: 'reason_pending'}, followup: {status: 'done', count: 14},
    reason: plan(100).fullScoreReason, clicks: ['submit'],
  });
});

test('填写评语已触发内嵌满分弹窗时，不再点下层提交', async t => {
  const page = await fixture(t, 100);
  await page.evaluate(() => {
    window.afterWrite = node => {
      if (node.id !== 'comment') return;
      reasonDialog();
      const modal = document.querySelector('.am-modal-wrap');
      document.querySelector('.TaskMainContent_main-1kn0G').append(modal);
      modal.querySelector('button').outerHTML = '<a id="confirm">确认</a>';
      modal.querySelector('#confirm').onclick = () => { addr.hash = '#/example'; };
    };
  });
  assert.deepEqual(await page.evaluate(p => applyPlan(p), plan(100)), {status: 'done', count: 14});
  assert.equal(await page.evaluate(() => document.querySelector('#reason').value), plan(100).fullScoreReason);
  assert.deepEqual(await page.evaluate(async () => {
    window.clicks = [];
    return {result: await ui.submit(() => running, expected), clicks};
  }), {result: {status: 'page'}, clicks: ['confirm']});
});

test('提交后未知路由或失效不误报全部完成', async t => {
  const page = await fixture(t);
  assert.equal((await page.evaluate(() => applyPlan(expected))).status, 'done');
  assert.deepEqual(await page.evaluate(async () => {
    window.clicks = [];
    document.querySelector('#submit').onclick = () => { addr.hash = '#/example'; window.running = false; };
    return {result: await ui.submit(() => running, expected), clicks};
  }), {result: {status: 'page'}, clicks: ['submit']});
});

test('同一 details 地址内回列表：旧卷仍在不当回执，真列表替换后交给下一次 advance', async t => {
  const page = await fixture(t);
  const result = await page.evaluate(async () => {
    addr.hash = '#/my-task/details/term/demo';
    await applyPlan(expected);
    window.clicks = [];
    document.querySelector('#submit').onclick = () => {
      document.body.insertAdjacentHTML('beforeend', '<h1>我的问卷</h1><p>1 未完成评价</p>');
      setTimeout(() => {
        document.querySelector('[class*="TaskMainContent_main-"]').remove();
        document.body.insertAdjacentHTML('beforeend', '<article id="next">下一门 授课教师：示例 进行中</article>');
      }, 120);
    };
    const submitted = await ui.submit(() => running, expected);
    const listing = ui.read();
    const preview = ui.advance();
    await new Promise(resolve => setTimeout(resolve, 350));
    return {submitted, listing, preview, next: ui.advance(), clicks};
  });
  assert.deepEqual(result, {
    submitted: {status: 'returned'}, listing: {listing: true},
    preview: {status: 'wait', detail: 'list_stabilizing'}, next: {status: 'advanced'}, clicks: ['submit', 'next'],
  });
});

test('错页、教师变化、取消、验证、禁用和缺失入口均不点击', async t => {
  const page = await fixture(t);
  const result = await page.evaluate(async () => {
    await applyPlan(expected);
    const submit = () => ui.submit(() => running, expected);
    const before = addr.hash;
    addr.hash = '#/example';
    const page = await submit();
    addr.hash = before;
    const changed = await ui.submit(() => running, {course: '示例课程', teacher: '占位'});
    const stopped = await ui.submit(() => false, expected);
    document.body.insertAdjacentHTML('beforeend', '<iframe></iframe>');
    const challenge = await submit();
    const advance = ui.advance();
    document.querySelector('iframe').remove();
    document.querySelector('#submit').outerHTML = '<a aria-disabled="true"><div>确定提交</div></a>';
    const disabled = await submit();
    document.querySelector('a').remove();
    return {page, changed, stopped, challenge, advance, disabled, missing: await submit()};
  });
  assert.deepEqual(result, {
    page: {status: 'page'}, changed: {status: 'page'}, stopped: {status: 'blocked', detail: 'interrupted'},
    challenge: {status: 'blocked', detail: 'challenge'}, advance: {status: 'blocked', detail: 'challenge'},
    disabled: {status: 'disabled'}, missing: {status: 'missing'},
  });
});

test('弹窗不消失则暂停，不重复确认；并发提交不重复点击', async t => {
  const page = await fixture(t);
  assert.equal((await page.evaluate(() => applyPlan(expected))).status, 'done');
  const result = await page.evaluate(async () => {
    window.clicks = [];
    document.querySelector('#submit').onclick = () => {
      document.body.insertAdjacentHTML('beforeend', '<div class="am-modal-wrap"><div>确认提交本次评价？</div><div>确定</div></div>');
    };
    const first = ui.submit(() => running, expected);
    const duplicate = await ui.submit(() => running, expected);
    return {first: await first, duplicate, clicks};
  });
  assert.deepEqual(result, {
    first: {status: 'blocked', detail: 'dialog'}, duplicate: {status: 'blocked', detail: 'lock'},
    clicks: ['submit', '确定'],
  });
});

test('切换教师跳过课程题、助教、已完成和当前项；本课程结束和全局完成分开', async t => {
  const page = await fixture(t, 89, true);
  const result = await page.evaluate(() => {
    window.clicks = [];
    const tabs = document.querySelector('.TaskMainContent_subTab-9p4BZ');
    const icon = '<i class="TaskMainContent_complete_icon-Cj6hd"></i>';
    tabs.firstElementChild.innerHTML += icon;
    tabs.insertAdjacentHTML('afterbegin', '<span>课程题</span><span>助教-示例</span>');
    const stay = ui.advance();
    tabs.lastElementChild.innerHTML += icon;
    tabs.insertAdjacentHTML('beforeend', '<div><div id="next" class="TaskMainContent_headerImgDiv-2ZUwS"><p>占位教师</p></div></div>');
    const advanced = ui.advance();
    tabs.querySelector('#next').innerHTML += icon;
    const finished = ui.advance();
    tabs.replaceChildren();
    return {stay, advanced, finished, empty: ui.advance(), clicks};
  });
  assert.deepEqual(result, {
    stay: {status: 'stay'}, advanced: {status: 'advanced'}, finished: {status: 'course_done'},
    empty: {status: 'wait', detail: 'tabs_loading'}, clicks: ['next'],
  });
});

async function listFixture(t) {
  const page = await fixture(t);
  await page.evaluate(() => {
    addr.hash = '#/my-task/details/term/demo';
    window.clicks = [];
    window.now = 0;
    Date.now = () => now;
    window.list = (count, body = '') => {
      document.body.innerHTML = '<h1>我的问卷</h1><section><span>' + count +
        '</span> 未完成评价</section><div>' + body + '</div>';
    };
    window.row = (id, status = '进行中') => '<article id="' + id + '"><div>课程' +
      id + '</div><div>授课教师：示例</div><span>' + status + '</span></article>';
  });
  return page;
}

test('我的问卷：空首帧、占位 0、骨架、无卡片和异步重绘均不报完成，重读只导航一次', async t => {
  const page = await listFixture(t);
  await page.setViewportSize({width: 320, height: 600});
  const result = await page.evaluate(() => {
    document.body.replaceChildren();
    const first = ui.advance();
    list(0);
    const zero = ui.advance();
    now += 5000;
    list(0, '<div aria-busy="true">正在加载</div>');
    const loading = ui.advance();
    list(10);
    const ten = ui.advance();
    const cards = row('done', '已完成') + row('first') + row('second');
    list(10, cards);
    const preview = ui.advance();
    now += 350;
    const open = ui.advance();
    list(10, cards);
    const duplicate = ui.advance();
    list(9, row('second'));
    const reload = ui.advance();
    now += 350;
    const next = ui.advance();
    list(0, row('second'));
    const stale = ui.advance();
    list(0, row('second', '已完成'));
    const checking = ui.advance();
    now += 1300;
    return {first, zero, loading, ten, preview, open, duplicate, reload, next, stale, checking, finished: ui.advance(), clicks, writes};
  });
  assert.deepEqual(result, {
    first: {status: 'wait', detail: 'list_loading'}, zero: {status: 'wait', detail: 'list_zero'},
    loading: {status: 'wait', detail: 'list_loading'}, ten: {status: 'wait', detail: 'list_loading'},
    preview: {status: 'wait', detail: 'list_stabilizing'}, reload: {status: 'wait', detail: 'list_stabilizing'},
    open: {status: 'advanced'}, duplicate: {status: 'wait', detail: 'list_opening'},
    next: {status: 'advanced'}, stale: {status: 'wait', detail: 'list_changed'},
    checking: {status: 'wait', detail: 'list_zero'}, finished: {status: 'all_done'},
    clicks: ['first', 'second'], writes: [],
  });
});

test('我的问卷：异步挂载待评卡片，未给总数也能打开第一门；仅有完成卡片不能报完成', async t => {
  const page = await listFixture(t);
  await page.setViewportSize({width: 360, height: 720});
  const result = await page.evaluate(async () => {
    Date.now = () => performance.now();
    document.body.innerHTML = '<h1>我的问卷</h1><section>未完成评价</section>';
    const listing = ui.read();
    const initial = ui.advance();
    const delay = ms => new Promise(resolve => setTimeout(resolve, ms));
    await delay(80);
    document.body.insertAdjacentHTML('beforeend', row('done', '已提交') + row('first') + row('second'));
    const preview = ui.advance();
    await delay(350);
    const opened = ui.advance();
    document.body.innerHTML = '<h1>我的问卷</h1><section>未完成评价</section>' + row('done', '已完成');
    const missing = ui.advance();
    await delay(1250);
    return {listing, initial, preview, opened, missing, late: ui.advance(), clicks};
  });
  assert.deepEqual(result.listing, {listing: true});
  assert.equal(result.initial.status, 'wait');
  assert.equal(result.preview.status, 'wait');
  assert.equal(result.opened.status, 'advanced');
  assert.equal(result.missing.status, 'wait');
  assert.equal(result.late.status, 'wait');
  assert.deepEqual(result.clicks, ['first']);
});

test('问卷标题尾部日期与未完成数量不拼接，邻近 0 不可代替未完成数量', async t => {
  const page = await listFixture(t);
  const result = await page.evaluate(() => {
    const check = () => {
      const first = ui.advance().status;
      now += 1500;
      return [first, ui.advance().status];
    };
    list(2, row('first') + row('second'));
    document.querySelector('h1').textContent = '我的问卷 2026';
    const open = check();
    list('', row('done', '已完成'));
    document.querySelector('h1').textContent = '我的问卷 0';
    const notZero = check();
    list(0, row('done', '已完成'));
    document.querySelector('h1').textContent = '我的问卷 2026';
    return {open, notZero, done: check(), clicks};
  });
  assert.deepEqual(result, {
    open: ['wait', 'advanced'], notZero: ['wait', 'wait'], done: ['wait', 'all_done'], clicks: ['first'],
  });
});

test('只显示 0 不能报完成：迟到的待评列表、空态、完成卡片与总计分别验证', async t => {
  const page = await listFixture(t);
  const result = await page.evaluate(() => {
    const check = (body, delay = 1500) => {
      list(0, body);
      const first = ui.advance().status;
      now += delay;
      return [first, ui.advance().status];
    };
    const late = check('', 9000);
    list(15, row('late'));
    const preview = ui.advance().status;
    now += 350;
    const opened = ui.advance().status;
    const empty = check('<p>暂无待评价课程</p>');
    const zeroTotal = check('<p>共0门课程</p><p>0 已完成评价</p>');
    const stats = check('<p>共15门课程</p><p>15 已完成评价</p>');
    const mismatch = check('<p>共15门课程</p><p>1 已完成评价</p>' + row('one', '已完成'));
    const complete = check(row('one', '已提交'));
    return {late, preview, opened, empty, zeroTotal, stats, mismatch, complete, clicks};
  });
  const ok = ['wait', 'all_done'], wait = ['wait', 'wait'];
  assert.deepEqual(result, {
    late: wait, preview: 'wait', opened: 'advanced', empty: ok, zeroTotal: wait,
    stats: ok, mismatch: wait, complete: ok, clicks: ['late'],
  });
});

test('真机末门返回：分行 0 未完成评价 + 未完成分页耗尽，稳定后才结束', async t => {
  const page = await listFixture(t);
  const result = await page.evaluate(() => {
    const check = (count, tab, extra = '') => {
      document.body.innerHTML = `<div><div><p>我的问卷</p><p>欢迎参加期末评价！</p></div>
        <div><p>${count}</p><p>未完成评价</p></div></div>
        <div role="tab" aria-selected="true">未完成</div><div role="tab">已完成</div>
        <div class="FinalDetailsMainContentZGKXJSDXCustomization_${tab}_pullScroll-new">
        <div>刷新完成</div>${extra}<p class="index_firstSpin-demo index_noMore-demo">没有更多数据了</p></div>`;
      const initial = ui.advance().status;
      now += 1500;
      return [initial, ui.advance().status];
    };
    return [check(0,'Finished'), check('','UnFinished'), check(1,'UnFinished'),
      check(0,'UnFinished','<div aria-busy="true"></div>'), check(0,'UnFinished',row('stale')),
      check(0,'UnFinished'), clicks];
  });
  const wait = ['wait','wait'];
  assert.deepEqual(result, [wait, wait, wait, wait, wait, ['wait','all_done'], []]);
});

test('答卷返回同一列表：上一张迟到卡片不会重开，待评数相同但课程换了可前进，逐次模拟重注入', async t => {
  const page = await listFixture(t);
  const result = await page.evaluate(source => {
    const original = addr.href;
    const advance = () => new Function('location', source + '\nreturn advanceTeachingRubric();')(addr);
    list(15, row('first'));
    const opening = advance();
    now += 350;
    const opened = advance();
    addr.hash = '#/my-task/answer-final-evaluate?demo=1';
    document.body.replaceChildren();
    advance();
    addr.href = original;
    list(15, row('first'));
    const stale = advance();
    now += 5000;
    const stillStale = advance();
    list(15, row('second'));
    const changed = advance();
    now += 350;
    const next = advance();
    return {opening, opened, stale, stillStale, changed, next, duplicate: advance(), clicks};
  }, source);
  const stabilizing = {status: 'wait', detail: 'list_stabilizing'};
  const pending = {status: 'wait', detail: 'list_opening'};
  assert.deepEqual(result, {
    opening: stabilizing, opened: {status: 'advanced'}, stale: pending, stillStale: pending,
    changed: stabilizing, next: {status: 'advanced'}, duplicate: pending, clicks: ['first', 'second'],
  });
});

test('重进答卷时当前标签已完成：发出切换信号，不覆盖旧分，弹窗阻断时不操作', async t => {
  const page = await fixture(t, 89, true);
  const result = await page.evaluate(async () => {
    window.clicks = [];
    const group = document.querySelector('[class*="TaskMainContent_subTab-"]');
    group.firstElementChild.id = 'next';
    group.lastElementChild.insertAdjacentHTML('beforeend', '<i class="TaskMainContent_complete_icon-demo"></i>');
    const completed = ui.read();
    const skipped = await applyPlan(expected);
    document.body.insertAdjacentHTML('beforeend', '<div role="dialog">请核对</div>');
    const blocked = ui.read();
    document.querySelector('[role="dialog"]').remove();
    return {completed, skipped, blocked, next: ui.advance(), writes, clicks};
  });
  assert.deepEqual(result, {
    completed: {listing: true}, skipped: {status: 'blocked', count: 0}, blocked: null,
    next: {status: 'advanced'}, writes: [], clicks: ['next'],
  });
});

test('进入课程题时转到待评教师，全部教师完成后只点同站的明确返回入口', async t => {
  const page = await fixture(t);
  const result = await page.evaluate(() => {
    window.clicks = [];
    const tabs = document.querySelector('[class*="TaskMainContent_subTab-"]');
    tabs.lastElementChild.textContent = '课程题';
    tabs.firstElementChild.id = 'teacher';
    const listing = ui.read();
    const advance = ui.advance();
    tabs.firstElementChild.innerHTML += '<i class="TaskMainContent_complete_icon-new"></i>';
    document.body.insertAdjacentHTML('beforeend',
      '<a href="https://example.invalid"><span>返回问卷列表</span></a>' +
      '<div id="back"><span style="pointer-events:none">返回我的问卷</span></div>');
    return {listing, advance, back: ui.advance(), clicks};
  });
  assert.deepEqual(result, {
    listing: {listing: true}, advance: {status: 'advanced'}, back: {status: 'advanced'}, clicks: ['teacher', 'back'],
  });
});

test('列表在错误来源、其他问卷、弹窗、标签重叠或禁用卡片时不点击，不误报全部完成', async t => {
  const page = await listFixture(t);
  const result = await page.evaluate(() => {
    const url = addr.href;
    const outcomes = [];
    const stored = document.body.innerHTML;
    for (const change of [
      () => { addr.hostname = 'example.invalid'; },
      () => { addr.hash = '#/my-task/answer-final-evaluate'; },
      () => { addr.hash = '#/other'; },
      () => { document.body.hidden = true; },
      () => { document.querySelector('h1').textContent = '其他任务'; },
      () => { document.querySelector('article').setAttribute('aria-disabled', 'true'); },
      () => { document.querySelector('article').style.display = 'none'; },
      () => { list(1, '<a href="https://example.invalid">授课教师：示例 进行中</a>'); },
      () => { list(1, '<div role="dialog">提示</div>' + row('wrong')); },
      () => { list(1, '<div class="captcha">等待处理</div>' + row('wrong')); },
      () => { list(1, '问卷类型：期中评价' + row('wrong')); },
      () => { list(1, row('wrong', '已结束') + row('wrong', '已评价')); },
      () => { list(1, row('wrong') + row('second')); },
      () => { list(1, row('wrong') + '<span>0 未完成评价</span>'); },
      () => { list(1, stored + row('wrong')); },
      () => { list(1, '<li><div>授课教师示例 进行中</div><div>已提交</div></li>'); },
      () => { list(1, '<div><div aria-disabled="true">授课教师示例 进行中</div></div>'); },
      () => { list('?', row('wrong')); },
      () => { list(0, '加载失败'); },
    ]) {
      addr.href = url;
      document.body.hidden = false;
      list(1, row('wrong'));
      change();
      outcomes.push(ui.advance().status);
    }
    return {outcomes, clicks, writes};
  });
  assert.ok(result.outcomes.every(s => ['blocked', 'page', 'wait', 'stay'].includes(s)), JSON.stringify(result));
  assert.deepEqual(result.clicks, []);
  assert.deepEqual(result.writes, []);
});

test('当前教师尚未完成不跳过，切换教师与明确返回列表入口最多各按一次', async t => {
  const page = await fixture(t);
  const result = await page.evaluate(() => {
    window.clicks = [];
    const icon = '<i class="TaskMainContent_complete_icon-new"></i>';
    const group = document.querySelector('[class*="TaskMainContent_subTab-"]');
    group.firstElementChild.id = 'teacher';
    const current = ui.advance();
    group.lastElementChild.innerHTML += icon;
    const next = ui.advance();
    group.innerHTML = group.innerHTML;
    const duplicate = ui.advance();
    group.firstElementChild.innerHTML += icon;
    const done = ui.advance();
    document.body.insertAdjacentHTML('beforeend', '<button id="back">返回问卷列表</button>');
    const back = ui.advance();
    return {current, next, duplicate, done, back, backAgain: ui.advance(), clicks};
  });
  assert.deepEqual(result, {
    current: {status: 'stay'}, next: {status: 'advanced'}, duplicate: {status: 'wait', detail: 'tab_opening'},
    done: {status: 'course_done'}, back: {status: 'advanced'},
    backAgain: {status: 'wait', detail: 'list_opening'}, clicks: ['teacher', 'back'],
  });
});

test('提交前重新核对完整方案、分项回显、评语与唯一按钮，拒绝填后修改和无方案的请求', async t => {
  const page = await fixture(t);
  const result = await page.evaluate(async () => {
    const submit = (data = expected) => ui.submit(() => running, data);
    const unfilled = await submit();
    await applyPlan(expected);
    const noPlan = await ui.submit(() => running);
    const wrongPlan = await submit({...expected, scores: expected.scores.toReversed()});
    const comment = document.querySelector('#comment');
    comment.value = '已修改';
    const manual = await submit();
    comment.value = expected.comment;
    document.querySelector('#i13').value = '1';
    const edited = await submit();
    document.querySelector('#i13').value = String(expected.scores.at(-1));
    document.querySelector('#submit').insertAdjacentHTML('afterend', '<button>提交评价</button>');
    return {unfilled, noPlan, wrongPlan, manual, edited, ambiguous: await submit()};
  });
  const changed = {status: 'blocked', detail: 'changed'};
  assert.deepEqual(result, {
    unfilled: changed, noPlan: {status: 'page'}, wrongPlan: changed, manual: changed, edited: changed,
    ambiguous: {status: 'blocked', detail: 'ambiguous'},
  });
});

test('请求未得到回执不能算提交成功，刷新前不重放；陌生确认框不点', async t => {
  const page = await fixture(t);
  const result = await page.evaluate(async () => {
    await applyPlan(expected);
    window.clicks = [];
    const submit = () => ui.submit(() => running, expected);
    let now = 0;
    Date.now = () => (now += 3500);
    const lost = await submit();
    const duplicate = await submit();
    addr.hash = '#/my-task/answer-final-evaluate?demo=2';
    document.querySelector('#submit').onclick = () => document.body.insertAdjacentHTML('beforeend',
      '<div role="dialog">服务异常，是否退出？<button>取消</button><button id="unexpected">确定</button></div>');
    Date.now = () => 0;
    const unknown = await submit();
    return {lost, duplicate, unknown, clicks};
  });
  assert.deepEqual(result, {
    lost: {status: 'blocked', detail: 'timeout'}, duplicate: {status: 'blocked', detail: 'already_sent'},
    unknown: {status: 'blocked', detail: 'dialog'}, clicks: ['submit', 'submit'],
  });
});

test('慢机延迟回显示例：不重发输入事件，当前项稳定后才继续下一题', async t => {
  const page = await fixture(t);
  const result = await page.evaluate(async () => {
    const box = document.querySelector('#i0').closest('[class*="index_sliderBox-"]');
    const echo = box.querySelector('[class*="index_sliderToolTip-"]');
    let late = false, early = false;
    window.afterWrite = node => {
      if (node.id === 'i0') {
        echo.textContent = '0';
        setTimeout(() => { echo.textContent = node.value; late = true; }, 150);
      } else if (!late) early = true;
    };
    return {result: await applyPlan(expected), early, writes};
  });
  assert.deepEqual(result, {result: {status: 'done', count: 14}, early: false,
    writes: [...maxima.map((_, i) => 'i' + i), 'comment']});
});

const limits = [10, 5, 10, 5, 5, 10, 10, 5, 15, 15, 10];
async function deviceRubric(page) {
  await page.evaluate(limits => {
    document.getElementById('length').textContent = '输入字\u00a00/3000';
    document.getElementById('submit').textContent = '提 交';
    expected.maxima = limits;
    expected.scores = limits.map((n, i) => n - Number(i < 100 - expected.score));
    for (const [i, input] of [...document.querySelectorAll('input')].entries()) {
      if (i >= limits.length) {
        input.closest('[class*="index_subjectItem-"]').remove();
        continue;
      }
      input.max = String(limits[i]);
      input.closest('[class*="index_sliderBox-"]').querySelector('[class*="index_silderTips-"] span:last-child').textContent = input.max;
    }
    window.afterWrite = node => {
      if (node.type !== 'number') return;
      const n = Number(node.value);
      node.value = n.toFixed(2);
      node.closest('[class*="index_sliderBox-"]').insertAdjacentHTML('afterend',
        `<div class="index_sliderDespBox-real">本题满分 <span class="index_maxValue-real">${node.max}</span> 分，评分 <span class="index_currentValue-real">${n}</span> 分</div>`);
    };
  }, limits);
}

test('真机首题 9.00 与 9 分等值，进度按题回传；恢复时跳过已核验项', async t => {
  const page = await fixture(t, 89);
  await deviceRubric(page);
  const result = await page.evaluate(async () => {
    const progress = [];
    const first = await ui.apply(expected, () => true, n => progress.push(n));
    const again = await applyPlan(expected);
    return {first, again, progress, writes, values:[...document.querySelectorAll('input')].map(n => n.value)};
  });
  const done = {status:'done', count:11};
  assert.deepEqual(result, {first:done, again:done, progress:limits.map((_, i) => i + 1),
    writes:[...limits.map((_, i) => 'i' + i), 'comment'], values:limits.map(n => (n-1).toFixed(2))});
});

test('评分不能四舍五入或容忍空值；文本框仍逐字回读', async t => {
  const page = await fixture(t);
  for (const value of ['9.01', '9.0000000000000001', '', '8.99']) {
    const result = await page.evaluate(async value => {
      const markup = document.body.innerHTML;
      window.afterWrite = node => { node.value = value; };
      const reply = await applyPlan(expected);
      document.body.innerHTML = markup;
      return {reply, writes:writes.splice(0)};
    }, value);
    assert.deepEqual(result, {reply:{status:'interrupted',count:0}, writes:['i0']});
  }
  const text = await page.evaluate(async () => {
    window.afterWrite = node => { if (node.id === 'comment') node.value = '9.00'; };
    return applyPlan({...expected,comment:'9'});
  });
  assert.deepEqual(text, {status:'interrupted',count:14});
});

test('真机 11 项包含两道 15 分和 3000 字计数器：保留题序、整数分值与满分回读', async t => {
  const page = await fixture(t, 100);
  await deviceRubric(page);
  const result = await page.evaluate(async () => {
    const read = ui.read();
    const applied = await applyPlan(expected);
    return {read, applied, total:document.querySelector('#total').textContent};
  });
  assert.deepEqual(result, {read:{...descriptor, maxima:limits, excellent:true},
    applied:{status:'reason_pending',count:11}, total:'100分'});
});

for (const score of [89, 99, 100]) {
  test(`真机路由 answer-Final-evaluate：${score} 分答卷提示、30 字、理由与连续确认和回执`, async t => {
    const page = await fixture(t, score, true);
    await deviceRubric(page);
    await page.setViewportSize({width: 360, height: 720});
    const result = await page.evaluate(async () => {
      window.clicks = [];
      addr.hash = '#/my-task/answer-Final-evaluate?semester=demo&TaskId=sample';
      const good = expected.score === 89;
      document.querySelector('.TaskMainContent_main-1kn0G').insertAdjacentHTML('afterbegin',
        '<p>请对课程满意与需改进的方面提交至少30个字以上评价和建议。</p>');
      const insert = html => document.body.insertAdjacentHTML('beforeend', html);
      insert(`<div class="ant-modal-wrap" style="position:fixed;inset:0;background:white">
        <div role="dialog" class="ant-modal ant-modal-confirm TaskMainContent_score_level_tips_modal-new">
        <button aria-label="Close"></button><span class="ant-modal-confirm-title">答卷提示</span>
        <div>教师姓名：<span class="TaskMainContent_tipsValue-new">示例教师</span></div>
        <div>评价等级：<span class="TaskMainContent_tipsValue-new">${good?'良好':'优秀'}</span></div>
        <div>教授课程：<span class="TaskMainContent_tipsValue-new">示例课程</span></div>
        <div>分数范围：<span class="TaskMainContent_tipsValue-new">${good?'[75,90)':'[90,100]'}</span></div>
        <p>*请按教师课程等级对应的分数范围进行评价，评价得分见上边分数栏。</p>
        <button id="understood" disabled><span>我知道了</span></button></div></div>`);
      const ok = document.getElementById('understood');
      const first = ui.read();
      ok.disabled = false;
      ok.onclick = () => document.querySelector('.ant-modal-wrap').remove();
      const second = ui.read(), snapshot = ui.read();
      const invalid = await applyPlan({...expected, comment:'字'.repeat(29)});
      if (writes.length || invalid.status !== 'blocked') throw Error('不合规短评语写入');
      expected.comment = '课程的重点介绍比较清晰，建议结合具体案例进一步说明容易混淆的知识点，并补充练习。';
      const submit = () => ui.submit(() => running, expected);
      const success = () => {
        insert('<div class="TaskMainContent_content-new"><p class="TaskMainContent_success_msg-new">提交成功</p>' +
          '<span id="nextCourse" class="TaskMainContent_next_btn-new">下一门课程</span></div>');
        document.getElementById('nextCourse').onclick = () => {
          document.querySelector('.TaskMainContent_content-new').remove();
          document.querySelector('[class*="TaskMainContent_headerImgDiv-"]').insertAdjacentHTML('beforeend',
            '<img alt="" class="TaskMainContent_complete_icon-new">');
        };
      };
      const explain = () => {
        insert('<div class="ant-modal index_ConfirmText-new"><p>提交说明</p><pre>请核对内容后提交</pre>' +
          '<button>取消</button><button disabled id="confirm"><span style="pointer-events:none">确定</span></button></div>');
        const confirm = document.getElementById('confirm');
        confirm.onclick = () => { confirm.parentElement.remove(); success(); };
        setTimeout(() => confirm.disabled = false, 170);
      };
      document.querySelector('#submit').onclick = () => {
        if (good) {
          insert('<div role="dialog">评分为 89 分, 确认提交？<a>取消</a><a id="scoreOk">确 定</a></div>');
          const b = document.getElementById('scoreOk');
          b.onclick = () => { b.parentElement.remove(); explain(); };
        } else {
          reasonDialog();
          const reasonButton = document.querySelector('.am-modal-wrap button');
          reasonButton.id = 'reasonOk';
          reasonButton.onclick = () => { document.querySelector('.am-modal-wrap').remove(); explain(); };
        }
      };
      await applyPlan(expected);
      let reply = await submit();
      if (!good) {
        if (reply.status !== 'reason_pending') throw Error('缺少高分理由');
        await applyPlan(expected);
        if (document.getElementById('reason').value !== (expected.fullScoreReason || expected.comment)) throw Error('理由错误');
        reply = await submit();
      }
      return {first, second, snapshot, reply, advance:ui.advance(), readAgain:ui.read(), clicks};
    });
    assert.deepEqual(result, {
      first: {waiting:'notice'}, second: {waiting:'notice'},
      snapshot: {...descriptor, maxima:limits, excellent:score !== 89, minComment:30},
      reply: {status:'submitted_current'}, advance:{status:'advanced'}, readAgain:{listing:true},
      clicks:['understood', 'submit', score === 89 ? 'scoreOk' : 'reasonOk', 'confirm', 'nextCourse'],
    });
  });
}

test('已提交图标先于 am-modal 回执：等入场结束，只点下一门，不点关闭或重提', async t => {
  const page = await fixture(t, 89, true);
  const result = await page.evaluate(async () => {
    window.clicks = [];
    await applyPlan(expected);
    document.querySelector('#submit').onclick = e => {
      e.target.disabled = true;
      e.target.textContent = '已提交';
      document.querySelector('[class*="TaskMainContent_headerImgDiv-"]').insertAdjacentHTML('beforeend',
        '<img class="TaskMainContent_complete_icon-test">');
    };
    const submitted = await ui.submit(() => running, expected);
    document.body.insertAdjacentHTML('beforeend', `<div class="am-modal-wrap" role="dialog">
      <div class="am-modal index_modal-test" style="opacity:0"><img class="index_close_btn-test" alt="">
      <div class="TaskMainContent_content-test"><p class="TaskMainContent_success_msg-test">提交成功</p>
      <span class="TaskMainContent_next_btn-test" id="next">下一门课程</span></div></div></div>`);
    const entering = ui.advance();
    document.querySelector('.am-modal').style.opacity = '1';
    const ready = ui.advance(), duplicate = ui.advance();
    return {submitted, entering:entering.status, ready, duplicate:duplicate.status, clicks};
  });
  assert.deepEqual(result, {submitted:{status:'submitted_current'}, entering:'wait',
    ready:{status:'advanced'}, duplicate:'wait', clicks:['submit','next']});
});

test('成功回执优先切课或返回，兼容末门非 button 操作；未知或冲突按钮不动', async t => {
  const page = await fixture(t);
  const variants = ['下一门课程','下一位教师','返回列表','查看结果','完成','确定','我知道了','返回问卷列表'];
  const result = await page.evaluate(labels => {
    window.clicks = [];
    const run = (label, extra = '') => {
      document.body.innerHTML = `<div role="alertdialog"><button id="close" aria-label="关闭">关闭</button>
        <p>提交成功</p><div id="go">${label}</div>${extra}</div>`;
      return ui.advance().status;
    };
    const statuses = labels.map(label => run(label));
    const conflict = run('下一门课程','<span>下一位教师</span>');
    const unsafe = run('下一门课程','<textarea></textarea>');
    const failure = run('下一门课程','<span>提交失败</span>');
    return {statuses, conflict, unsafe, failure, clicks};
  }, variants);
  assert.deepEqual(result, {statuses:variants.map(() => 'advanced'), conflict:'blocked', unsafe:'blocked',
    failure:'blocked', clicks:variants.map(() => 'go')});
});

test('答题成功或已提交成功只触发唯一下一位，未知弹窗不动', async t => {
  const page = await fixture(t);
  const result = await page.evaluate(() => {
    window.clicks = [];
    const run = title => {
      document.body.innerHTML = `<div role="dialog"><p>${title}</p><span id="go">下一位教师</span></div>`;
      return [ui.advance().status, ui.advance().status];
    };
    return [run('答题成功'), run('已提交成功'), run('未知提示'), clicks];
  });
  assert.deepEqual(result, [['advanced','wait'], ['advanced','wait'], ['blocked','blocked'], ['go','go']]);
});

test('15 门离线联跑：列表 → 分项 → 满分理由 → 回列表，逐门核对后才显示清零', {timeout: 30000}, async t => {
  const page = await fixture(t);
  await page.setViewportSize({width: 412, height: 812});
  const result = await page.evaluate(async plans => {
    const form = document.body.innerHTML;
    const delay = window.setTimeout.bind(window);
    // 该联跑的表单即时回显；异步、丢回执等另有真实计时测试。
    window.setTimeout = (fn, ms, ...args) => delay(fn, Math.min(ms, 2), ...args);
    window.clicks = [];
    const completed = [];
    const clock = Date.now.bind(Date);
    let shift = 0;
    Date.now = () => clock() + shift;
    const call = () => ui.advance().status;
    const show = () => {
      addr.hash = '#/my-task/details/term/demo';
      const remaining = plans.slice(completed.length);
      document.body.innerHTML = '<h1>我的问卷</h1><p>' + remaining.length + ' 未完成评价</p>' +
        remaining.map((p, i) => '<article id="card' + (completed.length + i) + '">' +
          p.course + '<span>授课教师：' + p.teacher + '</span><span>进行中</span></article>').join('') +
        '<p>' + completed.length + ' 已完成评价</p><p>共' + plans.length + '门课程</p>';
      for (const [i, card] of Array.from(document.querySelectorAll('article')).entries()) {
        card.onclick = () => render(remaining[i]);
      }
    };
    const render = target => {
      addr.hash = '#/my-task/answer-final-evaluate?demo=' + completed.length;
      document.body.innerHTML = form;
      document.querySelector('[class*="TaskMainContent_course_name_inner-"]').textContent = target.course;
      document.querySelector('[class*="TaskMainContent_active-"]').textContent = target.teacher;
      document.querySelector('#total').nextElementSibling.textContent = target.score === 89 ? '[75,90)' : '[90,100]';
      const confirm = () => {
        document.body.insertAdjacentHTML('beforeend',
          '<div class="am-modal-wrap"><div role="dialog">确认提交本次评价？<a>取消</a>' +
          '<a id="approve"><span style="pointer-events:none">确认提交</span></a></div></div>');
        document.querySelector('#approve').onclick = () => {
          completed.push([target.course, target.teacher, document.querySelector('#total').innerText,
            document.querySelector('#comment').value]);
          show();
        };
      };
      document.querySelector('#submit').onclick = () => {
        if (target.score !== 100) return confirm();
        reasonDialog();
        const modal = document.querySelector('.am-modal-wrap');
        modal.querySelector('button').outerHTML = '<div id="reason_ok"><span style="pointer-events:none">确认</span></div>';
        modal.querySelector('#reason_ok').onclick = () => {
          if (document.querySelector('#reason').value !== target.fullScoreReason) return;
          modal.remove();
          confirm();
        };
      };
    };
    show();
    for (const p of plans) {
      if (call() !== 'wait') throw Error('未等待列表稳定');
      shift += 350;
      if (call() !== 'advanced') throw Error('列表未打开');
      const state = ui.read();
      if (state?.course !== p.course || state?.teacher !== p.teacher || state?.excellent !== (p.score > 89)) {
        throw Error('教师或区间错位');
      }
      const first = await applyPlan(p);
      if (first.status !== (p.score === 100 ? 'reason_pending' : 'done')) throw Error('分项未填完');
      let result = await ui.submit(() => running, p);
      if (p.score === 100) {
        if (result.status !== 'reason_pending' || (await applyPlan(p)).status !== 'done') throw Error('理由未填完');
        result = await ui.submit(() => running, p);
      }
      if (result.status !== 'next') throw Error('回执异常：' + JSON.stringify(result));
    }
    const firstZero = call();
    shift += 1500;
    return {completed, firstZero, final: call(), clicks, writes: writes.length};
  }, Array.from({length: 15}, (_, i) => ({...plan([100, 99, 89][i % 3]), course: '课程' + i, teacher: '教师' + i})));
  assert.deepEqual(result.completed, Array.from({length: 15}, (_, i) =>
    ['课程' + i, '教师' + i, [100, 99, 89][i % 3] + '分', '讲解清楚']));
  assert.equal(result.firstZero, 'wait');
  assert.equal(result.final, 'all_done');
  assert.equal(result.writes, 15 * 15 + 5);
  assert.deepEqual(result.clicks, Array.from({length: 15}, (_, i) =>
    ['card' + i, 'submit', ...(i % 3 === 0 ? ['reason_ok'] : []), 'approve']).flat());
});
