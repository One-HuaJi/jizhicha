#pragma once

// Windows equivalents of the Temporal/DOM guards in TeachingWebForms.kt.
// The actual selectors, login, scoring and navigation live only in Android's
// five assets. These fragments never install a web-to-host messaging API.
namespace teaching {
constexpr char kStart[] = R"JS(
const current=()=>window[key]===slot && location.href===url;
const visible=n=>n.getClientRects().length && getComputedStyle(n).visibility==='visible' && getComputedStyle(n).opacity!=='0';
function challenge() {
  const q='[class*="captcha" i],[id*="captcha" i],input[autocomplete="one-time-code"]';
  return Array.from(document.querySelectorAll(login?q:q+',[class*="Login_sliderVerify-"]')).some(el=>{
    if(!visible(el))return false;
    if(login)return true;
    for(let p=el;p;p=p.parentElement)if(getComputedStyle(p).opacity==='0')return false;
    return Array.from(el.getClientRects()).some(r=>r.width>0 && r.height>0 &&
      r.left<innerWidth && r.top<innerHeight && r.right>0 && r.bottom>0);
  });
}
const active=()=>current() && !document.hidden && Date.now()<expires && !challenge();
const progress=(count,total)=>{
  if(active() && Number.isInteger(count) && Number.isInteger(total) &&
     count>0 && count<=total && total<=999)Object.assign(slot,{count,total});
};
function dialog(info) {
  const shown=(root,q)=>Array.from(root.querySelectorAll(q)).filter(visible);
  const dialogs=shown(document,'[role=dialog],[role=alertdialog],[aria-modal=true],.am-modal,.am-modal-wrap,.adm-dialog,.ant-modal,.ant-modal-wrap,.adm-modal,[class*="TaskMainContent_score_level_tips_modal-"]');
  const d=dialogs[dialogs.length-1];
  if(!d)return {title:'未检测到弹窗',buttons:'',region:0};
  const r=d.getBoundingClientRect(), cell=v=>Math.max(0,Math.min(2,Math.floor(3*v)));
  const region=1+cell((r.left+r.right)/(2*innerWidth))+3*cell((r.top+r.bottom)/(2*innerHeight));
  if(!info)return {region};
  const clean=n=>{
    const s=(n.innerText||'').replace(/\s+/g,'');
    return /^[\u3400-\u9fffA-Za-z！!？?（）()·]{1,18}$/.test(s) && !/姓名|学号|账号|密码|手机|邮箱/.test(s)?s:'';
  };
  const title=shown(d,'[role=heading],h1,h2,h3,h4,.ant-modal-title,.ant-modal-confirm-title,.am-modal-title,.adm-dialog-title,[class*="title" i]').map(clean).find(Boolean);
  const buttons=shown(d,'button,a,[role=button],.am-modal-button,[class*="btn" i]').map(clean).filter(Boolean);
  return {region,title:title||'未识别弹窗',buttons:[...new Set(buttons)].slice(0,4).join('、')};
}
if(location.href!==url || window!==top || document.hidden || Date.now()>=expires)return null;
window[key]=slot;
const publish=v=>{
  if(!current())return;
  if(!login && (v?.error || v?.waiting==='notice' || ['blocked','reason_pending','missing','disabled'].includes(v?.status||v)))slot.region=dialog(false).region;
  slot.result=typeof v==='string'?{status:v}:v;
};
async function run(){
)JS";
constexpr char kEnd[] = R"JS(
}
run().then(publish,()=>publish('interrupted'));
return slot;
})()
)JS";
constexpr char kRoster[] = R"JS(
const snapshot=readGradeRows(args?.advance===true);
if(snapshot)return snapshot;
if(teachingGradeDocument().dialogs().length)return {error:'dialog'};
const teachingDiagnostics=true;
const failure=
)JS";
constexpr char kRubric[] = R"JS(
const state=readTeachingRubric();
if(state)return state;
if(teachingRubricDocument().dialogs().length)return {error:'dialog'};
return null;
)JS";
constexpr char kLogin[] = R"JS(
const state=await prepareTeachingSchool(active,preparing);
if(preparing || state!=='ready')return state;
if(!active())return 'page';
return fillTeachingLogin(args);
)JS";
constexpr char kVerification[] = R"JS(
return await dragTeachingSlider(active, args);
)JS";
}  // namespace teaching
