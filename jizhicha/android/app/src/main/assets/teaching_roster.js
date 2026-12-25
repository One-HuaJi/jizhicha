(() => {
  'use strict';
  const diagnostics = typeof teachingDiagnostics !== 'undefined' && teachingDiagnostics === true;
  const compact = text => text.replace(/[\s\u200b]+/g, '');
  const choices = [];
  const counts = {};
  // 只记录结构计数。失败时不能带出已读取的行、原文、节点属性或异常。
  const fail = error => diagnostics ? {error, choices: Math.min(choices.length, 999), ...counts} : null;
  const status = /^(优秀|良好|合格|不合格|已选择|已提交|已完成|已评价|已评)$/;
  const decoration = /(^|[\s_-])(icon(font)?|divider|separator|spacer|hairline|clearfix)([\s_-]|$)/i;
  let hasGradedRow = false;
  let failure = 'unsupported';
  function abort(code) {
    failure = code;
    throw new Error();
  }
  const skip = /^(SCRIPT|STYLE|NOSCRIPT|TEMPLATE|SVG|IFRAME|OPTION|IMG)$/i;
  let count = 0;
  function read(node, parent, depth) {
    if (++count > 15000 || depth > 80) abort('limit');
    if (node.nodeType === 3) {
      const text = node.nodeValue.replace(/\s+/g, ' ');
      if (/^[\ue000-\uf8ff›»⌄∨▽▼▾→❯]+$/.test(text.trim())) return null;
      return text.trim() ? {text, children: [], parent} : null;
    }
    if (node.nodeType !== 1 || skip.test(node.tagName) || node.isContentEditable ||
        node.hidden || node.getAttribute('aria-hidden') === 'true') return null;
    const style = getComputedStyle(node);
    if (style.display === 'none' || style.visibility === 'hidden' ||
        style.visibility === 'collapse' || style.opacity === '0') return null;
    if (/^(FORM|INPUT|TEXTAREA|SELECT)$/i.test(node.tagName)) abort('page');
    const item = {parent, children: [], missingField: false,
      separator: node.getAttribute('role') === 'separator' ||
        /(^|[\s_-])(divider|separator|spacer)([\s_-]|$)/i.test(node.getAttribute('class') || ''),
      unavailable: node.disabled || node.getAttribute('aria-disabled') === 'true' ||
        node.getAttribute('aria-checked') === 'true' || node.getAttribute('aria-selected') === 'true'};
    for (const child of node.childNodes) {
      const part = read(child, item, depth + 1);
      if (part && part.empty) item.missingField = true;
      else if (part) item.children.push(part);
    }
    item.text = item.children.map(part => part.text).join('');
    if (!item.text) {
      if (/^(DIV|P|LABEL|SPAN)$/i.test(node.tagName) &&
          (!node.childNodes.length || item.missingField) &&
          node.getAttribute('role') !== 'separator' &&
          !decoration.test(node.getAttribute('class') || '')) {
        return {empty: true};
      }
      return null;
    }
    if (compact(item.text) === '选择') {
      if (!item.children.some(part => part.children.length && compact(part.text) === '选择')) {
        choices.push(item);
      }
    } else if (item.children.length >= 2 && status.test(compact(item.children[item.children.length - 1].text))) {
      // 名额区也可能有单独的“优秀”标签，不能把“6 优秀”当成已选行。
      const prefix = compact(item.children.slice(0, -1).map(part => part.text).join(''));
      if (prefix && !/^\d+$/.test(prefix) && !/您本次需要评价|各评价等级|请先选择教师|\d优秀|良好或|合格或/.test(prefix)) {
        hasGradedRow = true;
      }
    }
    return item;
  }

  try {
    if (location.origin !== 'https://jpv2-2.mycospxk.com' ||
        !/^\/wx\/(?:ver\d+\.\d+\.\d+\/)?index\.html$/.test(location.pathname)) return fail('origin');
    // 这是诊断用的后备读取器，也必须拒绝藏在别的路由、后台或已确认页中的旧名单。
    if (!document.body || document.hidden ||
        !/^#\/my-task-score-level\/(?:[^/?#]+\/){3}[^/?#]+\/?(?:\?[^#]*)?$/.test(location.hash)) return fail('page');
    const page = read(document.body, null, 0);
    if (!page || !page.text) return fail('page');
    const text = compact(page.text);
    if (/您已完成\d+位教师课程评价等级设置/.test(text) ||
        !text.includes('您本次需要评价') || !text.includes('请先选择教师课程等级再答卷')) {
      return fail('page');
    }
    const header = /您本次需要评价(\d{1,3})位教师课程[，,；;]各评价等级可选择人数为[：:](\d{1,3})优秀[、，,;；|｜/／·]?(\d{1,3})良好或合格或不合格/;
    const match = header.exec(text);
    if (!match || text.indexOf('您本次需要评价') !== text.lastIndexOf('您本次需要评价')) {
      return fail('header');
    }
    const total = Number(match[1]);
    const excellent = Number(match[2]);
    counts.total = total;
    counts.excellent = excellent;
    if (!/优秀[：:]?90[-~～—–－至]100分[，,、；;|｜/／]良好[：:]?75[-~～—–－至]90分/.test(text)) {
      return fail('bands');
    }
    if (!total || hasGradedRow || total !== choices.length || total !== excellent + Number(match[3])) {
      return fail('counts');
    }

    const rows = [];
    const seen = new Set();
    for (let button of choices) {
      counts.row = rows.length + 1;
      counts.depth = 0;
      delete counts.fields;
      // 只接受「课程、教师、选择」三项；前两项可能共用一个容器。
      let unavailable = button.unavailable;
      while (button.parent && button.parent.children.length === 1) {
        button = button.parent;
        unavailable ||= button.unavailable;
        counts.depth++;
      }
      if (!button.parent) return fail('row');
      const parts = button.parent.children;
      counts.fields = Math.min(parts.length - 1, 999);
      if (unavailable || button.parent.unavailable || button.parent.missingField ||
          parts[parts.length - 1] !== button) return fail('row');
      let fields = parts.slice(0, -1);
      while (fields.length === 1 && fields[0].children.length) {
        if (fields[0].missingField) return fail('row');
        fields = fields[0].children;
        counts.fields = Math.min(fields.length, 999);
        counts.depth++;
      }
      if (fields.length !== 2 || fields.some(field => field.separator || field.missingField)) {
        return fail('row');
      }
      const [course, teacher] = fields.map(field => field.text.trim());
      if (!compact(course) || !compact(teacher) || course.length > 240 || teacher.length > 100 ||
          [course, teacher].some(value => status.test(compact(value)) ||
            /您本次需要评价|请先选择教师课程等级|^选择$|^确认并提交$/.test(compact(value)))) return fail('row');
      const key = JSON.stringify([compact(course), compact(teacher)]);
      if (seen.has(key)) return fail('duplicate');
      seen.add(key);
      rows.push({course, teacher});
    }
    return {total, excellent, rows};
  } catch (_) {
    return fail(failure);
  }
})()
