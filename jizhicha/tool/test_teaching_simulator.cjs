'use strict';

const assert = require('node:assert/strict');
const {spawnSync} = require('node:child_process');
const {test} = require('node:test');
const {TeachingSimulator, simulate} = require('./teaching_simulator.cjs');

function setTarget(row, score) {
  row.score = score;
  row.fullScoreReason = score === 100 ? '该教师尽职尽责，完全符合满分' : '';
  row.scores = row.maxima.slice();
  // 确定性的合规样例，10 分题先各扣 1 分，随后给 5 分题分摊。
  const order = row.maxima.map((_, i) => i).sort((a, b) => row.maxima[b] - row.maxima[a]);
  for (let i = 0; i < 100 - score; i++) row.scores[order[i % order.length]]--;
}

function questionnaire(total = 19, excellent = 6) {
  const rows = Array.from({length: total}, (_, i) => {
    const course = '课程' + (i % 15);
    const teacher = '教师' + (i % 18);
    const maxima = [10, 5, 10, 5, 10, 10, 10, 10, 5, 5, 10, 10];
    if (i % 2) maxima.reverse();
    return {id: JSON.stringify([course, teacher]), course, teacher, maxima};
  });
  return {rows, excellent};
}

function fixture(form = questionnaire()) {
  const rows = form.rows.map(({maxima, ...fields}, i) => {
    const row = {...fields, maxima: maxima.slice(), comment: '-'};
    setTarget(row, i >= form.excellent ? 89 : i < 4 ? 100 : 99);
    return row;
  });
  return {rows, excellent: form.excellent};
}

const verify = plan => simulate({questionnaire: questionnaire(), plan});

test('独立问卷支持不同人数、零名额、全优秀和所有 5/10 分组合', () => {
  for (let tens = 0; tens <= 10; tens++) {
    for (const excellent of [0, 2, 5]) {
      const form = questionnaire(5, excellent);
      for (const row of form.rows) {
        row.maxima = [...Array(tens).fill(10), ...Array(20 - tens * 2).fill(5)];
      }
      const plan = fixture(form);
      plan.rows.reverse();
      assert.deepEqual(simulate({questionnaire: form, plan}), {
        ok: true, total: 5, excellent, good: 5 - excellent, fullMarks: Math.min(4, excellent),
        verified: 5, idempotent: true,
      });
    }
  }
});

test('题目、名单、名额不从答案反推；快照不能跟随输入修改', () => {
  for (const quota of [undefined, null, '1', -1, 0.5, 4]) {
    const form = questionnaire(3, 1);
    form.excellent = quota;
    assert.throws(() => new TeachingSimulator(form), /INVALID_QUOTA/);
  }
  assert.throws(() => new TeachingSimulator(questionnaire(0, 0)), /ROSTER_SIZE/);
  const bad = questionnaire();
  bad.rows[0].id = bad.rows[1].id;
  assert.throws(() => new TeachingSimulator(bad), /INVALID_ID/);
  for (const maxima of [Array(9).fill(10), Array(11).fill(10), Array(25).fill(4),
    [...Array(9).fill(10), 6, 4]]) {
    const form = questionnaire();
    form.rows[0].maxima = maxima;
    assert.throws(() => new TeachingSimulator(form), /INVALID_MAXIMA/);
  }
  const form = questionnaire();
  const sim = new TeachingSimulator(form);
  const plan = fixture(form);
  form.rows[0].maxima.reverse();
  form.excellent++;
  sim.lockGrades(plan);
  assert.equal(sim.fill(plan), true);
  // 伪造的全分答案本身仍合计 100 分，但题序与快照不一致。
  plan.rows[0].maxima.reverse();
  setTarget(plan.rows[0], 100);
  assert.throws(() => verify(plan), /FORM_CHANGED/);
  assert.throws(() => verify(fixture(questionnaire(19, 5))), /QUOTA_CHANGED/);
  const swapped = fixture();
  swapped.rows[0].id = '另一个编号';
  assert.throws(() => verify(swapped), /INVALID_ID/);
});

test('总分正确也拒绝单题清零、5 分题扣两分和过度集中扣分', () => {
  const sim = new TeachingSimulator(questionnaire());
  sim.lockGrades(fixture());
  for (const mutate of [
    r => { r.scores = r.maxima.slice(); r.scores[0] = 0; r.scores[2]--; },
    r => { r.scores[1]--; r.scores[3]++; },
    r => { r.scores[0]--; r.scores[2]--; r.scores[1]++; r.scores[3]++; },
  ]) {
    const plan = fixture();
    mutate(plan.rows[18]);
    assert.throws(() => sim.fill(plan), /UNEVEN_DEDUCTION/);
    assert.equal(sim.phase, 'locked');
    assert.throws(() => sim.readBack(plan.rows[0].id), /NOT_FILLED/);
  }
  assert.equal(sim.fill(fixture()), true);
});

test('同课多师、同师多课按 19 个独立编号反查分数与两种文本', () => {
  const plan = fixture();
  assert.equal(new Set(plan.rows.map(r => r.course)).size, 15);
  assert.equal(new Set(plan.rows.map(r => r.teacher)).size, 18);
  plan.rows[0].fullScoreReason = '案例贴近实践';
  plan.rows[18].comment = '例题清楚';
  const sim = new TeachingSimulator(questionnaire());
  assert.equal(sim.phase, 'draft');
  assert.throws(() => sim.fill(plan), /GRADES_REQUIRED/);
  sim.lockGrades(plan);
  assert.equal(sim.phase, 'locked');
  assert.equal(sim.fill(plan), true);
  assert.equal(sim.phase, 'complete');
  for (const [i, row] of plan.rows.entries()) {
    assert.deepEqual(sim.readBack(row.id), {grade: i < 6 ? 'excellent' : 'good',
      score: row.score, scores: row.scores, comment: row.comment, fullScoreReason: row.fullScoreReason});
  }
  assert.deepEqual(verify(plan), {ok: true, total: 19, excellent: 6, good: 13,
    fullMarks: 4, verified: 19, idempotent: true});
});

test('名额不符、漏选、多选、缺行、编号复用或调换均不锁定', () => {
  const sim = new TeachingSimulator(questionnaire());
  for (const [mutate, error] of [
    [p => p.excellent = 5, /QUOTA_CHANGED/],
    [p => setTarget(p.rows[5], 89), /QUOTA_MISMATCH/],
    [p => setTarget(p.rows[6], 99), /QUOTA_MISMATCH/],
    [p => p.rows.pop(), /ROSTER_SIZE/],
    [p => p.rows[1].id = p.rows[0].id, /INVALID_ID/],
    [p => p.rows[1].id = '未知问卷', /INVALID_ID/],
    [p => p.rows[1].score = 101, /INVALID_TARGET/],
  ]) {
    const plan = fixture();
    mutate(plan);
    assert.throws(() => sim.lockGrades(plan), error);
    assert.equal(sim.phase, 'draft');
  }
});

test('等级锁定后不能对调名额，答卷前可在 99 与 100 间切换', () => {
  const plan = fixture();
  const sim = new TeachingSimulator(questionnaire());
  sim.lockGrades(plan);
  setTarget(plan.rows[0], 89);
  setTarget(plan.rows[18], 100);
  assert.throws(() => sim.lockGrades(plan), /GRADES_LOCKED/);
  assert.throws(() => sim.fill(plan), /GRADES_LOCKED/);
  setTarget(plan.rows[0], 99);
  setTarget(plan.rows[18], 89);
  sim.fill(plan);
  assert.equal(sim.readBack(plan.rows[0].id).score, 99);
});

test('混合分值：拒绝缺题、越界、非整数、总分不符、上限变动；没有部分写入', () => {
  const plan = fixture();
  const sim = new TeachingSimulator(questionnaire());
  sim.lockGrades(plan);
  for (const [mutate, error] of [
    [r => r.scores.pop(), /INVALID_ITEM/],
    [r => r.scores[0] = -1, /INVALID_ITEM/],
    [r => r.scores[0] = 1.5, /INVALID_ITEM/],
    [r => r.scores[1] = 6, /INVALID_ITEM/],
    [r => r.scores[0]++, /SCORE_MISMATCH/],
    [r => r.maxima.reverse(), /FORM_CHANGED/],
  ]) {
    const bad = fixture();
    mutate(bad.rows[18]);
    assert.throws(() => sim.fill(bad), error);
    assert.equal(sim.phase, 'locked');
    assert.throws(() => sim.readBack(plan.rows[0].id), /NOT_FILLED/);
  }
  const invalid = questionnaire();
  invalid.rows[0].maxima[0] = 20;
  assert.throws(() => simulate({questionnaire: invalid, plan}), /INVALID_MAXIMA/);
});

test('只有 100 分要求满分理由，末尾评语按字素计数并拒绝空白', () => {
  const plan = fixture();
  plan.rows[1].fullScoreReason = '  ';
  assert.throws(() => verify(plan), /INVALID_REASON/);
  setTarget(plan.rows[1], 100);
  plan.rows[4].fullScoreReason = '意外残留';
  assert.throws(() => verify(plan), /INVALID_REASON/);
  setTarget(plan.rows[4], 99);
  plan.rows[18].comment = '　';
  assert.throws(() => verify(plan), /INVALID_COMMENT/);
  plan.rows[18].comment = '👍🏽'.repeat(300);
  assert.equal(verify(plan).verified, 19);
  plan.rows[18].comment += '字';
  assert.throws(() => verify(plan), /INVALID_COMMENT/);
});

test('重试与调序不重复写入，原始输入改动不会污染已锁定的结果', () => {
  const plan = fixture();
  const sim = new TeachingSimulator(questionnaire());
  sim.lockGrades(plan);
  sim.fill(plan);
  plan.rows.reverse();
  sim.lockGrades(plan);
  assert.equal(sim.fill(plan), false);
  const row = plan.rows[0];
  row.comment = '新文本';
  assert.throws(() => sim.fill(plan), /ALREADY_FILLED/);
  const scores = row.scores.slice();
  row.scores[0]++;
  sim.readBack(row.id).scores[1] = 0;
  assert.deepEqual(sim.readBack(row.id), {grade: 'good', score: 89,
    scores, comment: '-', fullScoreReason: ''});
});

test('CLI 从 stdin 读取 JSON，只输出汇总或固定错误码', () => {
  const run = input => spawnSync(process.execPath, [require.resolve('./teaching_simulator.cjs')],
    {input, encoding: 'utf8'});
  const plan = fixture();
  const good = run(JSON.stringify({questionnaire: questionnaire(), plan}));
  assert.equal(good.status, 0);
  assert.deepEqual(JSON.parse(good.stdout), verify(plan));
  const missingQuestionnaire = run(JSON.stringify(plan));
  assert.equal(missingQuestionnaire.status, 1);
  assert.deepEqual(JSON.parse(missingQuestionnaire.stdout), {ok: false, error: 'ROSTER_SIZE'});
  const invalid = run('非法输入');
  assert.equal(invalid.status, 1);
  assert.deepEqual(JSON.parse(invalid.stdout), {ok: false, error: 'INVALID_INPUT'});
});
