// 只从本人已登录的首页进入唯一的期末评价卡。没有可确认的唯一目标时交还给用户。
function openTeachingSurvey() {
  'use strict';
  try {
    if (window !== window.top || location.origin !== 'https://jpv2-2.mycospxk.com' ||
        !/^\/wx\/(?:ver\d+\.\d+\.\d+\/)?index\.html$/.test(location.pathname) ||
        !/^#\/home\/homepage\/main\/?(?:\?[^#]*)?$/.test(location.hash)) return 'manual';
    if (!document.body || document.hidden) return 'wait';
    const compact = n => n.innerText.replace(/[\s\u200b]+/g, '');
    const visible = el => {
      if (!el.isConnected || !el.getClientRects().length) return false;
      for (let p = el; p; p = p.parentElement) {
        const s = getComputedStyle(p);
        if (p.hidden || s.visibility !== 'visible' || s.display === 'none' || s.opacity === '0' ||
            p.getAttribute('aria-hidden') === 'true') return false;
      }
      return true;
    };
    const any = selector => Array.from(document.querySelectorAll(selector)).some(visible);
    if (any('iframe,[role=dialog],[role=alertdialog],.am-modal-wrap,' +
        '.ant-modal-wrap,.am-modal-mask,.ant-modal-mask,[aria-modal=true],[class*="captcha" i]')) return 'manual';
    if (any('.collegeItem,input[type=password]')) return 'wait';
    if (any('[aria-busy=true],[role=progressbar],.am-activity-indicator,.adm-loading,.ant-spin-spinning')) return 'wait';
    // CSS Modules 的散列值会随构建变化；子串选择器只缩小范围，还必须验证完整 class token 的前缀。
    const part = (node, prefix) => Array.from(node.classList)
      .some(token => token.startsWith(prefix) && token.length > prefix.length);
    const children = (node, tag) => Array.from(node.children).filter(el => el.tagName === tag && visible(el));
    const cards = Array.from(document.querySelectorAll('div[class*="Card_root-"]'))
      .filter(node => part(node, 'Card_root-') && visible(node));
    // 另一张同类型卡片即使仍缺标题或处于禁用态，也不能在多份问卷中擅自选第一份。
    if (cards.filter(card => /问卷类型[：:]期末评价/.test(compact(card))).length > 1) return 'manual';
    const targets = cards.filter(card => {
      const paragraphs = children(card, 'P');
      const titles = paragraphs.filter(p => part(p, 'Card_title-'));
      const contents = paragraphs.filter(p => part(p, 'Card_content-'));
      if (titles.length !== 1 || !compact(titles[0]) || contents.includes(titles[0])) return false;
      // 标题、问卷类型和栏目必须是不同的可见字段。允许类型前插入日期、副标题等元数据。
      const labels = paragraphs.filter(p => p !== titles[0] && !contents.includes(p) && compact(p) === '问卷调研');
      if (labels.length !== 1 || (compact(card).match(/问卷类型[：:]/g) || []).length !== 1) return false;
      return contents.some(p => {
        const parts = children(p, 'SPAN').map(compact);
        return parts.some((text, i) => /^问卷类型[：:]期末评价$/.test(text) ||
          (/^问卷类型[：:]$/.test(text) && parts[i + 1] === '期末评价'));
      });
    });
    if (!targets.length) return 'wait';
    if (targets.length !== 1) return 'manual';
    const card = targets[0];
    if (card.closest('button,a,form,[role="button"],[role="link"],[inert],[disabled],[aria-disabled="true"],' +
        '[data-disabled="true"],[aria-readonly="true"],[readonly],.disabled,.is-disabled') || part(card, 'Card_disabled-') ||
        card.querySelector('button,a,input,textarea,select,form,[role="button"],[role="link"],[contenteditable]') ||
        getComputedStyle(card).pointerEvents === 'none' ||
        /已截止|已过期|已提交|已完成|已答|已评价|已结束|已关闭|已失效|未开放|未开始|暂停|确认并提交/.test(compact(card))) return 'manual';
    const rect = card.getBoundingClientRect();
    if (!(rect.width > 0 && rect.height > 0)) return 'manual';
    for (const x of [.2, .5, .8]) {
      for (const y of [.2, .5, .8]) {
        const hit = document.elementFromPoint(rect.left + rect.width * x, rect.top + rect.height * y);
        if (!hit || !card.contains(hit)) return 'manual';
      }
    }
    card.click();
    return 'opened';
  } catch (_) {
    return 'manual';
  }
}
