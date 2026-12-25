#include "teaching_webview.h"

#include <WebView2.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shlobj.h>
#include <wrl.h>

#include <algorithm>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <nlohmann/json.hpp>
#include <regex>
#include <string>
#include <utility>

#include "teaching_forms.h"

namespace {
using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;
using V = flutter::EncodableValue;
using Channel = flutter::MethodChannel<V>;
using Call = flutter::MethodCall<V>;
using Reply = std::unique_ptr<flutter::MethodResult<V>>;
using Json = nlohmann::json;
using std::string;
using std::wstring;
namespace fs = std::filesystem;
constexpr char kType[] = "com.one.huaji/teaching_evaluation";
constexpr char kOrigin[] = "https://jpv2-2.mycospxk.com";
const auto* Codec() { return &flutter::StandardMethodCodec::GetInstance(); }

wstring Wide(const string& text) {
  int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.c_str(), -1,
                              nullptr, 0);
  if (!n) return {};
  wstring out(n, 0);
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.c_str(), -1,
                      out.data(), n);
  out.pop_back();
  return out;
}
string Utf8(PCWSTR text, size_t limit) {
  if (!text || wcsnlen(text, limit + 1) > limit) return {};
  int n = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, text, -1, nullptr,
                              0, nullptr, nullptr);
  if (!n) return {};
  string out(n, 0);
  WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, text, -1, out.data(), n,
                      nullptr, nullptr);
  out.pop_back();
  return out;
}
string TakeUrl(PWSTR text) {
  auto url = Utf8(text, 8192);
  CoTaskMemFree(text);
  return url;
}
Json Decode(const V& v) {
  if (auto s = std::get_if<string>(&v)) return *s;
  if (auto b = std::get_if<bool>(&v)) return *b;
  if (auto i = std::get_if<int32_t>(&v)) return *i;
  if (auto i = std::get_if<int64_t>(&v)) return *i;
  if (auto d = std::get_if<double>(&v)) return *d;
  if (auto items = std::get_if<flutter::EncodableList>(&v)) {
    auto a = Json::array();
    for (auto& item : *items) a.push_back(Decode(item));
    return a;
  }
  if (auto items = std::get_if<flutter::EncodableMap>(&v)) {
    auto m = Json::object();
    for (auto& item : *items)
      if (auto k = std::get_if<string>(&item.first))
        m[*k] = Decode(item.second);
    return m;
  }
  return nullptr;
}
V Encode(const Json& v) {
  if (v.is_string()) return V(v.get<string>());
  if (v.is_boolean()) return V(v.get<bool>());
  if (v.is_number_integer()) return V(v.get<int32_t>());
  if (v.is_number_float()) return V(v.get<double>());
  if (v.is_object()) {
    flutter::EncodableMap m;
    for (auto it = v.begin(); it != v.end(); ++it)
      m.emplace(V(it.key()), Encode(it.value()));
    return V(m);
  }
  return V();
}
string Text(const Json& v, const char* k) {
  auto it = v.find(k);
  return it != v.end() && it->is_string() ? it->get<string>() : "";
}
int Count(const Json& v, const char* k, int fallback = 0) {
  auto it = v.find(k);
  return it != v.end() && it->is_number_integer() && *it >= 0 && *it <= 999
             ? it->get<int>()
             : fallback;
}
bool In(const string& value, std::initializer_list<const char*> choices) {
  return std::find(choices.begin(), choices.end(), value) != choices.end();
}

fs::path ProfileRoot() {
  PWSTR raw = nullptr;
  if (FAILED(SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr, &raw)))
    return {};
  fs::path root(raw);
  CoTaskMemFree(raw);
  for (auto name : {L"Jizhicha", L"webview2"}) {
    root /= name;
    auto attrs = GetFileAttributesW(root.c_str());
    if (attrs != INVALID_FILE_ATTRIBUTES &&
        (attrs & FILE_ATTRIBUTE_REPARSE_POINT))
      return {};
  }
  return root;
}
bool ProfileName(const string& name) {
  return name.size() == 64 &&
         name.find_first_not_of("0123456789abcdef") == string::npos;
}
bool ClearProfiles() {
  auto root = ProfileRoot();
  if (root.empty()) return false;
  std::error_code ec;
  if (!fs::exists(root, ec)) return !ec;
  bool ok = true;
  for (fs::directory_iterator it(root, ec), end; !ec && it != end;
       it.increment(ec)) {
    auto path = it->path();
    if (!ProfileName(path.filename().u8string())) continue;
    auto attrs = GetFileAttributesW(path.c_str());
    if (attrs == INVALID_FILE_ATTRIBUTES ||
        (attrs & FILE_ATTRIBUTE_REPARSE_POINT) ||
        !(attrs & FILE_ATTRIBUTE_DIRECTORY)) {
      ok = false;
      continue;
    }
    std::error_code error;
    fs::remove_all(path, error);
    if (error) ok = false;
  }
  return !ec && ok;
}
string Asset(const string& name) {
  wchar_t exe[32768];
  auto n = GetModuleFileNameW(nullptr, exe, 32768);
  if (!n || n >= 32768) return {};
  auto dir = fs::path(exe).parent_path() /
             L"data/flutter_assets/android/app/src/main/assets";
  std::ifstream file(dir / ("teaching_" + name + ".js"), std::ios::binary);
  return string(std::istreambuf_iterator<char>(file), {});
}

bool Allowed(const string& url, bool initial = false) {
  if (url.size() > 8192 || url.find_first_of("\\\r\n\t") != string::npos ||
      url.find('\0') != string::npos)
    return false;
  auto path = initial ? "/wx/" : "/";
  return url.rfind(string(kOrigin) + path, 0) == 0 ||
         url.rfind(string(kOrigin) + ":443" + path, 0) == 0;
}
struct Route {
  string url, document, stage = "other", display = "other";
  bool app = false, redirect = false, list = false, answer = false;
  explicit Route(const string& value = "")
      : url(value), document(url.substr(0, url.find('#'))) {
    if (!Allowed(url, true)) return;
    auto path = document.substr(document.find('/', 8));
    path.resize(path.find('?') == string::npos ? path.size() : path.find('?'));
    static const std::regex appPath(R"(/wx/(ver\d+\.\d+\.\d+/)?index\.html)");
    if (path.size() > 128 || !std::regex_match(path, appPath)) return;
    app = true;
    if (document == url) return;
    auto hash = url.substr(document.size() + 1);
    hash = hash.substr(0, hash.find('?'));
    if (!hash.empty() && hash.back() == '/') hash.pop_back();
    static const std::regex grades(
        R"(/my-task-score-level/([^/?#]+/){3}[^/?#]+/?)");
    static const std::regex details(R"(/my-task/details/[^?#]+)",
                                    std::regex::icase);
    static const std::regex middle(
        R"(/middle-page/%2fmy-task%2fanswer-final-evaluate%3f[^/#]+)",
        std::regex::icase);
    if (hash == "/user/login")
      stage = "login";
    else if (hash == "/home/homepage/main")
      stage = "home";
    else if (std::regex_match(hash, grades)) {
      stage = "grades";
      display = "/my-task-score-level/…";
    } else {
      list = std::regex_match(hash, details);
      answer = _stricmp(hash.c_str(), "/my-task/answer-final-evaluate") == 0;
      redirect = std::regex_match(hash, middle);
      if (list || answer || redirect) {
        stage = "rubric";
        display = list       ? "/my-task/details/…"
                  : redirect ? "/middle-page/…"
                             : hash;
      }
    }
  }
};

// Each slot is one document-bound operation. In particular, a successful
// apply is a single-use capability, not permission to retry a submission.
struct Job {
  Reply reply;
  string method, key;
  Route from;
  int count = 0, total = 0;
  ULONGLONG deadline = 0;
  Json plan;
  bool polling = false;
};
class Portal : public std::enable_shared_from_this<Portal> {
 public:
  Portal(flutter::BinaryMessenger* messenger, HWND parent, int id,
         string profile, bool assisted)
      : channel_(messenger, string(kType) + "/" + std::to_string(id), Codec()),
        parent_(parent),
        profile_(profile),
        assisted_(assisted) {}
  void Listen() {
    channel_.SetMethodCallHandler(
        [weak = weak_from_this()](const Call& call, Reply reply) {
          if (auto self = weak.lock())
            self->Handle(call, std::move(reply));
          else
            reply->NotImplemented();
        });
  }
  ~Portal() {
    channel_.SetMethodCallHandler(nullptr);
    Close();
  }
  bool closed() const { return closed_; }

 private:
  Channel channel_;
  HWND parent_, host_ = nullptr;
  string profile_, entry_, last_stage_;
  bool assisted_, active_ = true, visible_ = false, closed_ = false,
                  loading_ = true, attempted_ = false;
  bool bound_ = false, grades_ready_ = false;
  Json rubric_ready_;
  RECT rect_{0, 0, 412, 700};
  Route route_;
  Reply opening_;
  ComPtr<ICoreWebView2Controller> controller_;
  ComPtr<ICoreWebView2_4> web_;
  std::unique_ptr<Job> job_;
  int last_region_ = 0;
  UINT64 navigation_ = 0;
  void Emit(const string& method, const Json& value = nullptr) {
    if (!closed_)
      channel_.InvokeMethod(method, std::make_unique<V>(Encode(value)));
  }
  void Open(const string& url, Reply reply);
  bool Setup(ICoreWebView2Controller* controller);
  void Opened(bool ok) {
    if (opening_) {
      auto reply = std::move(opening_);
      reply->Success(V(ok));
    }
  }
  void Close() {
    if (closed_) return;
    closed_ = true;
    Opened(false);
    Cancel();
    if (controller_) controller_->Close();
    web_.Reset();
    controller_.Reset();
    if (host_) {
      SetWindowLongPtrW(host_, GWLP_USERDATA, 0);
      DestroyWindow(host_);
      host_ = nullptr;
    }
  }
  void Layout() {
    if (!host_) return;
    int width = std::max(1L, rect_.right), height = std::max(1L, rect_.bottom);
    bool show = visible_ && active_;
    if (!show && IsChild(host_, GetFocus())) SetFocus(parent_);
    EnableWindow(host_, show);
    // IsVisible=false sets document.hidden. While the assistant works, keep
    // rendering at the exact phone size, clipped outside the Flutter HWND.
    SetWindowPos(host_, HWND_TOP, show ? rect_.left : -width - 32, rect_.top,
                 width, height, SWP_NOACTIVATE | SWP_SHOWWINDOW);
    if (controller_) {
      controller_->put_Bounds({0, 0, width, height});
      controller_->put_IsVisible(active_);
      controller_->NotifyParentWindowPositionChanged();
    }
  }
  void UpdateRoute(bool fresh = false) {
    PWSTR raw = nullptr;
    web_->get_Source(&raw);
    auto url = TakeUrl(raw);
    if (!Allowed(url)) return;
    if (fresh || route_.url != url) {
      route_ = Route(url);
      last_region_ = 0;
      last_stage_.clear();
      Cancel(true);
    }
    if (!assisted_ || !active_ || loading_ || last_stage_ == route_.stage)
      return;
    last_stage_ = route_.stage;
    if (last_stage_ == "login") attempted_ = false;
    Emit("stage", last_stage_);
  }
  void Handle(const Call& call, Reply reply);
  void Start(const string& method, const Json& args, Reply reply);
  void Evaluate(const string& script);
  void Poll();
  void Finish(Json data, bool valid, bool moved = false);
  void Cancel(bool moved = false) {
    bound_ = grades_ready_ = false;
    rubric_ready_ = nullptr;
    if (job_) Finish(nullptr, false, moved);
  }
  void ReturnToList();
};

void Portal::Open(const string& url, Reply reply) {
  auto root = ProfileRoot();
  if (!Allowed(url, true) || host_ || root.empty()) {
    reply->Success(V(false));
    return;
  }
  const auto dir = root / profile_;
  std::error_code error;
  fs::create_directories(dir, error);
  if (error ||
      (GetFileAttributesW(dir.c_str()) & FILE_ATTRIBUTE_REPARSE_POINT)) {
    reply->Success(V(false));
    return;
  }
  host_ = CreateWindowExW(
      0, L"STATIC", nullptr, WS_CHILD | WS_CLIPCHILDREN | WS_CLIPSIBLINGS, 0, 0,
      0, 0, parent_, nullptr, GetModuleHandle(nullptr), nullptr);
  if (!host_) {
    reply->Success(V(false));
    return;
  }
  SetWindowLongPtrW(host_, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
  Layout();
  entry_ = url;
  opening_ = std::move(reply);
  auto handler = Callback<
      ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
      [weak = weak_from_this(), dir](HRESULT hr,
                                     ICoreWebView2Environment* env) -> HRESULT {
        auto self = weak.lock();
        if (!self || self->closed_) return S_OK;
        ComPtr<ICoreWebView2Environment7> env7;
        PWSTR raw = nullptr;
        if (FAILED(hr) || !env ||
            FAILED(env->QueryInterface(IID_PPV_ARGS(&env7))) ||
            FAILED(env7->get_UserDataFolder(&raw)) || !raw) {
          self->Opened(false);
          return S_OK;
        }
        // Reject policy/environment overrides that merge two student profiles.
        std::error_code ec;
        bool same = fs::equivalent(dir, fs::path(raw), ec);
        CoTaskMemFree(raw);
        if (!same || ec) {
          self->Opened(false);
          return S_OK;
        }
        auto created =
            Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
                [weak](HRESULT status,
                       ICoreWebView2Controller* controller) -> HRESULT {
                  if (auto owner = weak.lock(); owner && !owner->closed_)
                    owner->Opened(SUCCEEDED(status) && controller &&
                                  owner->Setup(controller));
                  else if (controller)
                    controller->Close();
                  return S_OK;
                });
        if (FAILED(
                env->CreateCoreWebView2Controller(self->host_, created.Get())))
          self->Opened(false);
        return S_OK;
      });
  if (FAILED(CreateCoreWebView2EnvironmentWithOptions(nullptr, dir.c_str(),
                                                      nullptr, handler.Get())))
    Opened(false);
}

bool Portal::Setup(ICoreWebView2Controller* controller) {
  controller_ = controller;
  ComPtr<ICoreWebView2> base;
  ComPtr<ICoreWebView2Settings> settings;
  ComPtr<ICoreWebView2Settings4> mobile;
  if (FAILED(controller_->get_CoreWebView2(&base)) || FAILED(base.As(&web_)) ||
      FAILED(web_->get_Settings(&settings)) || FAILED(settings.As(&mobile)))
    return false;
  mobile->put_AreDevToolsEnabled(FALSE);
  mobile->put_IsWebMessageEnabled(FALSE);
  mobile->put_AreHostObjectsAllowed(FALSE);
  mobile->put_AreDefaultContextMenusEnabled(FALSE);
  mobile->put_AreBrowserAcceleratorKeysEnabled(FALSE);
  mobile->put_IsZoomControlEnabled(FALSE);
  mobile->put_IsStatusBarEnabled(FALSE);
  mobile->put_IsGeneralAutofillEnabled(FALSE);
  mobile->put_IsPasswordAutosaveEnabled(FALSE);
  PWSTR raw = nullptr;
  mobile->get_UserAgent(&raw);
  wstring ua = raw ? raw : L"";
  CoTaskMemFree(raw);
  auto start = ua.find(L"("), end = ua.find(L")");
  auto chrome = ua.find(L"Chrome/");
  if (start == wstring::npos || end == wstring::npos ||
      chrome == wstring::npos || end <= start)
    return false;
  ua = ua.substr(0, ua.find(L' ', chrome)) + L" Mobile Safari/537.36";
  ua.replace(start, end - start + 1, L"(Linux; Android 13; Mobile)");
  if (FAILED(mobile->put_UserAgent(ua.c_str()))) return false;
  auto weak = weak_from_this();
  EventRegistrationToken token{};
  if (FAILED(web_->add_NavigationStarting(
          Callback<ICoreWebView2NavigationStartingEventHandler>(
              [weak](
                  ICoreWebView2*,
                  ICoreWebView2NavigationStartingEventArgs* event) -> HRESULT {
                auto self = weak.lock();
                PWSTR raw = nullptr;
                event->get_Uri(&raw);
                auto url = TakeUrl(raw);
                if (!self || self->closed_ || !Allowed(url)) {
                  event->put_Cancel(TRUE);
                  if (self) self->Emit("blocked");
                  return S_OK;
                }
                event->get_NavigationId(&self->navigation_);
                self->loading_ = true;
                self->Cancel();
                return S_OK;
              })
              .Get(),
          &token)))
    return false;
  if (FAILED(web_->add_SourceChanged(
          Callback<ICoreWebView2SourceChangedEventHandler>(
              [weak](ICoreWebView2*,
                     ICoreWebView2SourceChangedEventArgs* event) -> HRESULT {
                BOOL fresh = FALSE;
                event->get_IsNewDocument(&fresh);
                if (auto self = weak.lock(); self && !self->closed_)
                  self->UpdateRoute(fresh != FALSE);
                return S_OK;
              })
              .Get(),
          &token)))
    return false;
  if (FAILED(web_->add_NavigationCompleted(
          Callback<ICoreWebView2NavigationCompletedEventHandler>(
              [weak](
                  ICoreWebView2*,
                  ICoreWebView2NavigationCompletedEventArgs* event) -> HRESULT {
                auto self = weak.lock();
                if (!self || self->closed_) return S_OK;
                UINT64 id = 0;
                event->get_NavigationId(&id);
                if (id != self->navigation_) return S_OK;
                BOOL success = FALSE;
                event->get_IsSuccess(&success);
                ComPtr<ICoreWebView2NavigationCompletedEventArgs2> extra;
                int code = 0;
                if (SUCCEEDED(event->QueryInterface(IID_PPV_ARGS(&extra))))
                  extra->get_HttpStatusCode(&code);
                if (!success || code >= 400) {
                  self->Emit("failed");
                  return S_OK;
                }
                self->loading_ = false;
                self->UpdateRoute();
                self->Emit("ready");
                return S_OK;
              })
              .Get(),
          &token)))
    return false;
  if (FAILED(web_->add_NewWindowRequested(
          Callback<ICoreWebView2NewWindowRequestedEventHandler>(
              [weak](ICoreWebView2*,
                     ICoreWebView2NewWindowRequestedEventArgs* e) -> HRESULT {
                e->put_Handled(TRUE);
                if (auto self = weak.lock()) self->Emit("blocked");
                return S_OK;
              })
              .Get(),
          &token)))
    return false;
  if (FAILED(web_->add_DownloadStarting(
          Callback<ICoreWebView2DownloadStartingEventHandler>(
              [](ICoreWebView2*, ICoreWebView2DownloadStartingEventArgs* e)
                  -> HRESULT { return e->put_Cancel(TRUE); })
              .Get(),
          &token)))
    return false;
  web_->add_PermissionRequested(
      Callback<ICoreWebView2PermissionRequestedEventHandler>(
          [](ICoreWebView2*,
             ICoreWebView2PermissionRequestedEventArgs* e) -> HRESULT {
            return e->put_State(COREWEBVIEW2_PERMISSION_STATE_DENY);
          })
          .Get(),
      &token);
  web_->add_ProcessFailed(
      Callback<ICoreWebView2ProcessFailedEventHandler>(
          [weak](ICoreWebView2*,
                 ICoreWebView2ProcessFailedEventArgs* e) -> HRESULT {
            COREWEBVIEW2_PROCESS_FAILED_KIND kind{};
            e->get_ProcessFailedKind(&kind);
            if (kind ==
                    COREWEBVIEW2_PROCESS_FAILED_KIND_BROWSER_PROCESS_EXITED ||
                kind == COREWEBVIEW2_PROCESS_FAILED_KIND_RENDER_PROCESS_EXITED)
              if (auto self = weak.lock()) self->Emit("failed");
            return S_OK;
          })
          .Get(),
      &token);
  Layout();
  return SUCCEEDED(web_->Navigate(Wide(entry_).c_str()));
}

void Portal::Handle(const Call& call, Reply reply) {
  const auto& method = call.method_name();
  auto args = call.arguments() ? Decode(*call.arguments()) : Json();
  if (method == "destroyWeb") {
    Close();
    reply->Success(V(true));
    return;
  }
  if (closed_) {
    reply->Success();
    return;
  }
  if (method == "open" && args.is_string()) {
    Open(args.get<string>(), std::move(reply));
    return;
  }
  if (method == "setBounds") {
    if (args.is_array() && args.size() == 5 && args[0].is_number_integer() &&
        args[1].is_number_integer() && args[2].is_number_integer() &&
        args[3].is_number_integer()) {
      rect_ = {args[0].get<LONG>(), args[1].get<LONG>(), args[2].get<LONG>(),
               args[3].get<LONG>()};
      visible_ = args[4] == true;
      Layout();
    }
    reply->Success();
    return;
  }
  if (method == "back") {
    BOOL back = FALSE;
    if (web_) web_->get_CanGoBack(&back);
    reply->Success(V(back && SUCCEEDED(web_->GoBack())));
    return;
  }
  if (method == "setActive") {
    active_ = args == true;
    if (!active_ && (job_ || grades_ready_ || !rubric_ready_.is_null()))
      Cancel();
    Layout();
    if (active_ && web_) UpdateRoute();
    reply->Success();
    return;
  }
  if (!assisted_) {
    reply->NotImplemented();
    return;
  }
  if (method == "cancelWork") {
    Cancel();
    reply->Success(V(true));
    return;
  }
  if (web_ && active_ && !loading_) UpdateRoute();
  if (!web_ || !active_ || loading_ || !route_.app || job_) {
    if (method == "findSurvey")
      reply->Success(V("manual"));
    else if (In(method, {"confirmGrades", "submitRubric", "advanceRubric",
                         "submitLogin"}))
      reply->Success(Encode({{"status", "page"}}));
    else if (method == "fillLogin")
      reply->Success(V("page"));
    else
      reply->Success();
    return;
  }
  Start(method, args, std::move(reply));
}

void Portal::Start(const string& method, const Json& args, Reply reply) {
  const auto& stage = route_.stage;
  const bool login = stage == "login", grades = stage == "grades",
             rubric = stage == "rubric";
  auto status = [&](const char* value) {
    reply->Success(Encode({{"status", value}}));
  };
  int timeout = 2000, total = 0;
  string asset, body;
  Json input;
  if (method == "pageInfo") {
    if (!grades && !rubric) {
      reply->Success();
      return;
    }
    body = "return dialog(true);";
  } else if (method == "findSurvey") {
    if (stage != "home" || attempted_) {
      reply->Success(V("manual"));
      return;
    }
    attempted_ = true;
    timeout = 1500;
    asset = "navigation";
    body = "return active()?openTeachingSurvey():'manual';";
  } else if (method == "sessionStatus") {
    asset = "login";
    body = "return teachingSessionState();";
  } else if (In(method, {"fillLogin", "prepareSchool", "completeSlider",
                         "submitLogin"})) {
    if (!login) {
      if (method == "completeSlider")
        reply->Success(
            Encode({{"status", "page"}, {"attempts", 0}, {"dpr", 1.0}}));
      else if (method == "submitLogin")
        status("page");
      else
        reply->Success(V("page"));
      return;
    }
    asset = "login";
    if (method == "completeSlider") {
      timeout = 9500;
      body = teaching::kVerification;
    } else if (method == "submitLogin") {
      timeout = 4000;
      body = "return active()?submitTeachingLogin(active):'blocked';";
    } else {
      if (method == "fillLogin") {
        auto user = Text(args, "username"), pass = Text(args, "password");
        if (user.empty() || pass.empty() || user.size() > 256 ||
            pass.size() > 1024) {
          reply->Success(V("failed"));
          return;
        }
        input = {{"username", user}, {"password", pass}};
      }
      timeout = 8000;
      body = string("const preparing=") +
             (method == "prepareSchool" ? "true;" : "false;") +
             teaching::kLogin;
    }
  } else if (method == "roster" || method == "rubric") {
    if ((method == "roster" ? !grades : !rubric)) {
      reply->Success();
      return;
    }
    if (route_.redirect) {
      reply->Success(V(R"({"waiting":"entering_rubric"})"));
      return;
    }
    Cancel();
    asset = stage;
    body = "if(challenge())return {error:'challenge'};\n";
    if (grades) {
      auto diagnostic = Asset("roster");
      if (diagnostic.empty()) {
        reply->Success();
        return;
      }
      input = args;
      body +=
          teaching::kRoster + diagnostic +
          "\n;return failure?.error?failure:{error:'unsupported',choices:0};";
    } else
      body += teaching::kRubric;
  } else if (method == "applyGrades" || method == "applyRubric") {
    grades_ready_ = false;
    rubric_ready_ = nullptr;
    auto it = args.find(grades ? "rows" : "scores");
    if (!bound_ || (method == "applyGrades" ? !grades : !rubric) ||
        it == args.end() || !it->is_array() || it->empty() ||
        it->size() > 999 || args.dump().size() > 524288) {
      reply->Success(Encode({{"status", "changed"}, {"count", 0}}));
      return;
    }
    total = static_cast<int>(it->size());
    asset = stage;
    timeout = grades ? 65000 : 20000;
    input = args;
    body = grades ? "return applyTeachingGrades(args,active,progress);"
                  : "return applyTeachingRubric(args,active,progress);";
  } else if (method == "confirmGrades") {
    if (!grades || !bound_ || !grades_ready_) {
      status("page");
      return;
    }
    grades_ready_ = false;
    asset = stage;
    timeout = 23000;
    body = "return confirmTeachingGrades(active);";
  } else if (method == "submitRubric" || method == "advanceRubric") {
    bool submit = method == "submitRubric";
    if (!submit && route_.redirect) {
      status("wait");
      return;
    }
    if (!rubric || (submit && (!bound_ || rubric_ready_.is_null()))) {
      status("page");
      return;
    }
    input = std::move(rubric_ready_);
    rubric_ready_ = nullptr;
    asset = stage;
    timeout = submit ? 22000 : 5000;
    body = submit ? "return submitTeachingRubric(active,args);"
                  : "return active()?advanceTeachingRubric():'interrupted';";
  } else {
    reply->NotImplemented();
    return;
  }
  const auto js = asset.empty() ? string() : Asset(asset);
  GUID guid{};
  wchar_t id[40]{};
  if ((!asset.empty() && js.empty()) || FAILED(CoCreateGuid(&guid)) ||
      !StringFromGUID2(guid, id, 40)) {
    reply->Success();
    return;
  }
  job_ = std::make_unique<Job>();
  job_->reply = std::move(reply);
  job_->from = route_;
  job_->method = method;
  job_->total = total;
  job_->key = "teaching_" + Utf8(id, 40);
  job_->deadline = GetTickCount64() + timeout;
  if (method == "applyRubric") job_->plan = input;
  auto expires = std::chrono::duration_cast<std::chrono::milliseconds>(
                     std::chrono::system_clock::now().time_since_epoch())
                     .count() +
                 timeout;
  auto script = "(()=>{const key=" + Json(job_->key).dump() +
                ",slot={},url=" + Json(route_.url).dump() +
                ",expires=" + std::to_string(expires) +
                ",login=" + (login ? "true" : "false") +
                ",args=" + input.dump() + ";\n" + teaching::kStart + js + "\n" +
                body + "\n" + teaching::kEnd;
  if (!SetTimer(host_, 1, 90, [](HWND hwnd, UINT, UINT_PTR, DWORD) {
        auto self =
            reinterpret_cast<Portal*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
        if (self) self->Poll();
      })) {
    Finish(nullptr, false);
    return;
  }
  Evaluate(script);
}

void Portal::Evaluate(const string& script) {
  job_->polling = true;
  auto handler = Callback<ICoreWebView2ExecuteScriptCompletedHandler>(
      [weak = weak_from_this(), key = job_->key](HRESULT hr,
                                                 PCWSTR raw) -> HRESULT {
        auto self = weak.lock();
        if (!self || self->closed_ || !self->job_ || self->job_->key != key)
          return S_OK;
        self->UpdateRoute();
        if (!self->job_ || self->job_->key != key) return S_OK;
        auto& job = *self->job_;
        job.polling = false;
        auto result = Json::parse(Utf8(raw, 262400), nullptr, false);
        if (FAILED(hr) || !result.is_object() ||
            GetTickCount64() >= job.deadline) {
          self->Finish(nullptr, false);
          return S_OK;
        }
        int count = Count(result, "count");
        if (count > job.count && count <= job.total &&
            Count(result, "total") == job.total) {
          job.count = count;
          self->Emit("progress", {{"kind", job.from.stage},
                                  {"count", count},
                                  {"total", job.total}});
        }
        int region = Count(result, "region");
        if (region > 0 && region <= 9 && region != self->last_region_ &&
            In(job.from.stage, {"grades", "rubric"})) {
          self->last_region_ = region;
          self->Emit("dialogRegion", region);
        }
        if (result.contains("result")) self->Finish(result["result"], true);
        return S_OK;
      });
  if (FAILED(web_->ExecuteScript(Wide(script).c_str(), handler.Get())))
    Finish(nullptr, false);
}
void Portal::Poll() {
  if (!job_) return;
  if (GetTickCount64() >= job_->deadline) {
    Finish(nullptr, false);
    return;
  }
  if (!job_->polling) Evaluate("window[" + Json(job_->key).dump() + "]||null");
}

// No blind GoBack: use the browser's actual preceding history entry, not a
// list inferred from SourceChanged (replaceState can replace a history item).
void Portal::ReturnToList() {
  auto handler =
      Callback<ICoreWebView2CallDevToolsProtocolMethodCompletedHandler>(
          [weak = weak_from_this(), key = job_->key](HRESULT hr,
                                                     PCWSTR raw) -> HRESULT {
            auto self = weak.lock();
            if (!self || !self->job_ || self->job_->key != key) return S_OK;
            auto history = Json::parse(Utf8(raw, 524288), nullptr, false);
            int index = Count(history, "currentIndex");
            bool advanced = false;
            if (SUCCEEDED(hr) && index > 0 && history.contains("entries") &&
                history["entries"].is_array() &&
                history["entries"].size() > static_cast<size_t>(index)) {
              auto& items = history["entries"];
              Route previous(Text(items[index - 1], "url"));
              if (previous.list && previous.document == self->route_.document &&
                  Text(items[index], "url") == self->route_.url &&
                  self->route_.answer && self->active_)
                advanced = SUCCEEDED(self->web_->GoBack());
            }
            if (self->job_ && self->job_->key == key)
              self->Finish({{"status", advanced ? "advanced" : "course_done"}},
                           true);
            return S_OK;
          });
  job_->polling = true;
  if (FAILED(web_->CallDevToolsProtocolMethod(L"Page.getNavigationHistory",
                                              L"{}", handler.Get())))
    Finish({{"status", "course_done"}}, true);
}

void Portal::Finish(Json data, bool valid, bool moved) {
  if (!job_) return;
  auto code = Text(data, "status");
  if (valid && job_->method == "advanceRubric" && code == "course_done" &&
      !job_->polling && route_.answer) {
    ReturnToList();
    return;
  }
  auto job = std::move(job_);
  KillTimer(host_, 1);
  if (web_)
    web_->ExecuteScript(
        Wide("delete window[" + Json(job->key).dump() + "]").c_str(), nullptr);
  auto& method = job->method;
  auto& reply = job->reply;
  const bool same = moved && job->from.document == route_.document &&
                    job->from.url != route_.url;
  const bool grades = job->from.stage == "grades";
  Json out;
  if (method == "roster" || method == "rubric") {
    if (valid && data.is_object()) {
      auto json = data.dump();
      if (json.size() <= 262144) {
        bound_ = data.contains(grades ? "rows" : "maxima");
        out = json;
      }
    }
  } else if (method == "pageInfo") {
    if (valid) {
      out = {
          {"route", route_.display}, {"title", nullptr}, {"buttons", nullptr}};
      static const std::wregex safe(
          L"[\u3400-\u9fffA-Za-z！!？?（）()·、]{1,76}");
      for (auto key : {"title", "buttons"}) {
        auto label = Text(data, key);
        if (label.size() <= 304 && label.find('\0') == string::npos &&
            std::regex_match(Wide(label), safe))
          out[key] = label;
      }
    }
  } else if (method == "sessionStatus") {
    ComPtr<ICoreWebView2CookieManager> cookies;
    if (valid && SUCCEEDED(web_->get_CookieManager(&cookies))) {
      bool storage = data.contains("hasStorage") && data["hasStorage"] == true;
      auto result = std::shared_ptr<flutter::MethodResult<V>>(std::move(reply));
      auto done = Callback<ICoreWebView2GetCookiesCompletedHandler>(
          [weak = weak_from_this(), storage, result](
              HRESULT hr, ICoreWebView2CookieList* list) -> HRESULT {
            UINT count = 0;
            if (SUCCEEDED(hr) && list) list->get_Count(&count);
            if (auto self = weak.lock(); self && !self->closed_)
              result->Success(
                  Encode({{"hasCookie", count > 0}, {"hasStorage", storage}}));
            return S_OK;
          });
      if (FAILED(cookies->GetCookies(Wide(route_.url).c_str(), done.Get())))
        result->Success(
            Encode({{"hasCookie", false}, {"hasStorage", storage}}));
      return;
    }
  } else if (method == "findSurvey") {
    if (valid && code == "wait") attempted_ = false;
    out = valid && In(code, {"opened", "wait"}) ? code : "manual";
  } else if (method == "prepareSchool" || method == "fillLogin") {
    out = !valid ? "page"
          : In(code, {"ready", "filled", "fields", "school", "page", "failed"})
              ? code
              : "failed";
  } else if (method == "completeSlider") {
    double dpr = data.contains("dpr") && data["dpr"].is_number()
                     ? data["dpr"].get<double>()
                     : 1.0;
    int attempts = data.contains("attempts") && data["attempts"].is_number_integer()
                       ? data["attempts"].get<int>()
                       : 0;
    out = {{"status",
            valid && In(code, {"passed", "manual", "missing", "failed", "timeout"})
                ? code
                : "page"},
           {"attempts", attempts},
           {"dpr", dpr}};
  } else if (method == "submitLogin") {
    if (same && route_.stage != "login")
      code = "left_login";
    else if (!valid || !In(code, {"submitted", "left_login", "missing",
                                  "disabled", "blocked"}))
      code = "page";
    out = {{"status", code}};
  } else if (method == "applyGrades" || method == "applyRubric") {
    int count = Count(data, "count", job->count);
    if (count > job->total) count = job->count;
    if (!valid || !In(code, {"done", "changed", "blocked", "unsupported",
                             "interrupted", "reason_pending"}))
      code = "interrupted";
    if (count == job->total && bound_) {
      if (grades && code == "done") grades_ready_ = true;
      if (!grades && In(code, {"done", "reason_pending"}))
        rubric_ready_ = job->plan;
    }
    out = {{"status", code}, {"count", count}};
  } else if (method == "confirmGrades") {
    if (same && route_.stage == "rubric")
      code = "left_grades";
    else if (valid && code == "interrupted")
      code = "blocked";
    else if (!valid || !In(code, {"submitted", "left_grades", "incomplete",
                                  "missing", "disabled", "blocked"}))
      code = "page";
    out = {{"status", code}};
  } else {
    bool submit = method == "submitRubric";
    bool list = same && job->from.answer && route_.list;
    bool answer =
        same && ((job->from.list && route_.answer) || route_.redirect);
    if (In(code, {"interrupted", "blocked"}))
      code = "blocked";
    else if (submit && list)
      code = "returned";
    else if (!submit && (list || answer))
      code = "advanced";
    else if (!valid ||
             !(submit ? In(code, {"next", "returned", "submitted_current",
                                  "reason_pending", "missing", "disabled"})
                      : In(code, {"advanced", "all_done", "stay", "wait",
                                  "course_done"})))
      code = "page";
    out = {{"status", code}};
  }
  if (out.is_object() && In(job->from.stage, {"grades", "rubric"}) &&
      out.contains("status")) {
    static const std::regex tag("[a-z0-9_:-]{1,32}");
    for (auto key : {"detail", "reason"}) {
      auto value = Text(data, key);
      if ((grades || string(key) == "detail") && value.size() <= 32 &&
          std::regex_match(value, tag))
        out[key] = value;
    }
  }
  reply->Success(Encode(out));
}
}  // namespace

struct TeachingWebView::Bridge {
  Channel factory, profiles;
  std::shared_ptr<Portal> view;
  int next = 0;
  Bridge(flutter::BinaryMessenger* messenger, HWND parent)
      : factory(messenger, kType, Codec()),
        profiles(messenger, "com.one.huaji/teaching_profile", Codec()) {
    factory.SetMethodCallHandler(
        [this, messenger, parent](const Call& call, Reply reply) {
          if (call.method_name() != "create" || !call.arguments()) {
            reply->NotImplemented();
            return;
          }
          auto args = Decode(*call.arguments());
          auto profile = Text(args, "profile");
          if (!ProfileName(profile) || (view && !view->closed())) {
            reply->Error("unavailable");
            return;
          }
          view = std::make_shared<Portal>(messenger, parent, ++next, profile,
                                          args["assisted"] == true);
          view->Listen();
          reply->Success(V(next));
        });
    profiles.SetMethodCallHandler([this](const Call& call, Reply reply) {
      if (call.method_name() != "clearAllProfiles") {
        reply->NotImplemented();
        return;
      }
      reply->Success(V((!view || view->closed()) && ClearProfiles()));
    });
  }
  ~Bridge() {
    factory.SetMethodCallHandler(nullptr);
    profiles.SetMethodCallHandler(nullptr);
  }
};
TeachingWebView::TeachingWebView(flutter::BinaryMessenger* messenger,
                                 HWND parent)
    : bridge_(std::make_unique<Bridge>(messenger, parent)) {}
TeachingWebView::~TeachingWebView() = default;
