'use strict';

// 本地测试夹具：等级与分值仅保存在当前进程，与线上问卷无关。
const {readFileSync} = require('node:fs');
const {isDeepStrictEqual} = require('node:util');
const characters = new Intl.Segmenter('zh', {granularity: 'grapheme'});
const sum = values => values.reduce((s, n) => s + n, 0);
const nonblank = value => typeof value === 'string' && value.trim().length > 0;

class SimulationError extends Error {}
function check(ok, code) {
  if (!ok) throw new SimulationError(code);
}

class TeachingSimulator {
  #forms = new Map();
  #quota;
  #grades;
  #answers;

  constructor(questionnaire) {
    // 名额和题目来自独立的问卷快照，不能从待核验的答案推断。
    const forms = questionnaire?.rows;
    check(Array.isArray(forms) && forms.length > 0 && forms.length <= 999, 'ROSTER_SIZE');
    this.#quota = questionnaire.excellent;
    check(Number.isInteger(this.#quota) && this.#quota >= 0 && this.#quota <= forms.length,
      'INVALID_QUOTA');
    for (const form of forms) {
      check(nonblank(form?.id) && !this.#forms.has(form.id), 'INVALID_ID');
      const {id, maxima} = form;
      check(Array.isArray(maxima) && maxima.length >= 10 && maxima.length <= 20 &&
        [...maxima].every(n => n === 5 || n === 10) && sum(maxima) === 100, 'INVALID_MAXIMA');
      this.#forms.set(id, maxima.slice());
    }
  }

  get phase() {
    return this.#answers ? 'complete' : this.#grades ? 'locked' : 'draft';
  }

  #gradePlan(plan) {
    check(plan?.excellent === this.#quota, 'QUOTA_CHANGED');
    check(Array.isArray(plan.rows) && plan.rows.length === this.#forms.size, 'ROSTER_SIZE');
    const grades = new Map();
    for (const row of plan.rows) {
      check(this.#forms.has(row?.id) && !grades.has(row.id), 'INVALID_ID');
      check([89, 99, 100].includes(row.score), 'INVALID_TARGET');
      grades.set(row.id, row.score >= 90 ? 'excellent' : 'good');
    }
    const excellent = [...grades.values()].filter(g => g === 'excellent').length;
    check(excellent === plan.excellent, 'QUOTA_MISMATCH');
    check(!this.#grades || isDeepStrictEqual(grades, this.#grades), 'GRADES_LOCKED');
    return grades;
  }

  lockGrades(plan) {
    this.#grades = this.#gradePlan(plan);
  }

  fill(plan) {
    check(this.#grades, 'GRADES_REQUIRED');
    this.#gradePlan(plan);
    const answers = new Map();
    for (const {id, score, scores, maxima, comment, fullScoreReason} of plan.rows) {
      check(isDeepStrictEqual(maxima, this.#forms.get(id)), 'FORM_CHANGED');
      check(Array.isArray(scores) && scores.length === maxima.length &&
        [...scores].every((n, i) => Number.isInteger(n) && n >= 0 && n <= maxima[i]), 'INVALID_ITEM');
      check(sum(scores) === score, 'SCORE_MISMATCH');
      // 一项清零也能凑出 89 分。独立核验单项扣分和两组题目的权重。
      const loss = maxima.map((max, i) => max - scores[i]);
      check(loss.every((n, i) => n <= maxima[i] / 5 &&
        (score !== 89 || maxima[i] !== 10 || n >= 1)), 'UNEVEN_DEDUCTION');
      const tenLoss = loss.filter((_, i) => maxima[i] === 10);
      check(Math.abs(sum(tenLoss) * 100 - (100 - score) * tenLoss.length * 10) < 100,
        'UNEVEN_DEDUCTION');
      check(score === 100 ? nonblank(fullScoreReason) : fullScoreReason === '', 'INVALID_REASON');
      check(nonblank(comment) && [...characters.segment(comment)].length <= 300, 'INVALID_COMMENT');
      answers.set(id, {scores: scores.slice(), comment, fullScoreReason});
    }
    // 整批核对后再落入内存，同一计划重试不重复写入。
    if (this.#answers) {
      check(isDeepStrictEqual(this.#answers, answers), 'ALREADY_FILLED');
      return false;
    }
    this.#answers = answers;
    return true;
  }

  readBack(id) {
    const answer = this.#answers?.get(id);
    check(answer, 'NOT_FILLED');
    return {grade: this.#grades.get(id), score: sum(answer.scores), scores: answer.scores.slice(),
      comment: answer.comment, fullScoreReason: answer.fullScoreReason};
  }
}

function simulate(input) {
  const simulator = new TeachingSimulator(input?.questionnaire);
  const plan = input.plan;
  simulator.lockGrades(plan);
  simulator.fill(plan);
  simulator.lockGrades(plan);
  const idempotent = !simulator.fill(plan);
  let excellent = 0, fullMarks = 0, verified = 0;
  for (const row of plan.rows) {
    const actual = simulator.readBack(row.id);
    check(actual.score === row.score && isDeepStrictEqual(actual.scores, row.scores) &&
      actual.comment === row.comment &&
      actual.fullScoreReason === row.fullScoreReason &&
      actual.grade === (actual.score >= 90 ? 'excellent' : 'good'), 'READBACK_MISMATCH');
    if (actual.grade === 'excellent') excellent++;
    if (actual.score === 100) fullMarks++;
    verified++;
  }
  return {ok: true, total: plan.rows.length, excellent, good: verified - excellent,
    fullMarks, verified, idempotent};
}

module.exports = {TeachingSimulator, simulate};

if (require.main === module) {
  try {
    const input = JSON.parse(readFileSync(0, 'utf8').replace(/^\uFEFF/, ''));
    console.log(JSON.stringify(simulate(input)));
  } catch (error) {
    const code = error instanceof SimulationError ? error.message : 'INVALID_INPUT';
    console.log(JSON.stringify({ok: false, error: code}));
    process.exitCode = 1;
  }
}
