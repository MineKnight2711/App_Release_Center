#include "include/amc_app_guard/amc_app_guard_plugin_c_api.h"

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>
#include <wtsapi32.h>

#include <memory>
#include <thread>

#include "app_catalog.h"
#include "process_watcher.h"
#include "service_client.h"

namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using Result = flutter::MethodResult<EncodableValue>;

constexpr UINT kEventMessage = WM_APP + 1;
constexpr UINT kAsyncMessage = WM_APP + 2;
constexpr wchar_t kWindowClass[] = L"AmcAppGuardMessageWindow";

const EncodableValue* Find(const EncodableMap& map, const char* key) {
  const auto it = map.find(EncodableValue(key));
  return it == map.end() ? nullptr : &it->second;
}

int64_t Int(const EncodableValue* value) {
  if (!value) return 0;
  if (const auto* narrow = std::get_if<int32_t>(value)) return *narrow;
  if (const auto* wide = std::get_if<int64_t>(value)) return *wide;
  return 0;
}

std::string Text(const EncodableMap& map, const char* key) {
  const auto* value = Find(map, key);
  const auto* text = value ? std::get_if<std::string>(value) : nullptr;
  return text ? *text : std::string();
}

bool Flag(const EncodableMap& map, const char* key, bool fallback) {
  const auto* value = Find(map, key);
  const auto* flag = value ? std::get_if<bool>(value) : nullptr;
  return flag ? *flag : fallback;
}

const EncodableList* List(const EncodableMap& map, const char* key) {
  const auto* value = Find(map, key);
  return value ? std::get_if<EncodableList>(value) : nullptr;
}

EncodableValue AppValue(const amc_guard::AppInfo& app) {
  using amc_guard::WideToUtf8;
  EncodableMap map{
      {EncodableValue("name"), EncodableValue(WideToUtf8(app.name))},
      {EncodableValue("path"), EncodableValue(WideToUtf8(app.path))},
      {EncodableValue("exe"), EncodableValue(WideToUtf8(app.exe))},
      {EncodableValue("originalFileName"), EncodableValue(WideToUtf8(app.original))},
      {EncodableValue("productName"), EncodableValue(WideToUtf8(app.product))},
  };
  if (!app.icon.empty()) map[EncodableValue("icon")] = EncodableValue(app.icon);
  return EncodableValue(map);
}

EncodableValue AppList(const std::vector<amc_guard::AppInfo>& apps) {
  EncodableList list;
  for (const auto& app : apps) list.push_back(AppValue(app));
  return EncodableValue(list);
}

struct AsyncReply {
  std::unique_ptr<Result> result;
  EncodableValue value;
};

HINSTANCE ModuleInstance() {
  HMODULE module = nullptr;
  GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
                         GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                     reinterpret_cast<LPCWSTR>(&ModuleInstance), &module);
  return module;
}

class AppGuardPlugin : public flutter::Plugin {
 public:
  explicit AppGuardPlugin(flutter::PluginRegistrarWindows* registrar) {
    WNDCLASSEXW window_class{};
    window_class.cbSize = sizeof(window_class);
    window_class.lpfnWndProc = &AppGuardPlugin::WndProc;
    window_class.hInstance = ModuleInstance();
    window_class.lpszClassName = kWindowClass;
    RegisterClassExW(&window_class);
    window_ = CreateWindowExW(0, kWindowClass, L"", 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr,
                              ModuleInstance(), nullptr);
    if (window_) {
      SetWindowLongPtrW(window_, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
      // Screen lock and unlock, for relocking unlocked apps.
      WTSRegisterSessionNotification(window_, NOTIFY_FOR_THIS_SESSION);
    }

    const HWND target = window_;
    watcher_ = std::make_unique<amc_guard::ProcessWatcher>([target](amc_guard::Event event) {
      auto* payload = new amc_guard::Event(std::move(event));
      if (!target || !PostMessageW(target, kEventMessage, 0, reinterpret_cast<LPARAM>(payload))) {
        delete payload;
      }
    });

    channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
        registrar->messenger(), "amc/app_guard", &flutter::StandardMethodCodec::GetInstance());
    channel_->SetMethodCallHandler(
        [this](const auto& call, auto result) { Handle(call, std::move(result)); });
  }

  ~AppGuardPlugin() override {
    // Stops both threads and ends anything still waiting for a password.
    watcher_.reset();
    if (channel_) channel_->SetMethodCallHandler(nullptr);
    if (window_) {
      WTSUnRegisterSessionNotification(window_);
      SetWindowLongPtrW(window_, GWLP_USERDATA, 0);
      DestroyWindow(window_);
    }
  }

 private:
  static LRESULT CALLBACK WndProc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
    auto* self = reinterpret_cast<AppGuardPlugin*>(GetWindowLongPtrW(window, GWLP_USERDATA));
    if (message == kEventMessage) {
      std::unique_ptr<amc_guard::Event> event(reinterpret_cast<amc_guard::Event*>(lparam));
      if (self) self->Dispatch(*event);
      return 0;
    }
    if (message == WM_WTSSESSION_CHANGE && self &&
        (wparam == WTS_SESSION_LOCK || wparam == WTS_SESSION_UNLOCK)) {
      self->channel_->InvokeMethod(
          "session", std::make_unique<EncodableValue>(EncodableMap{
                         {EncodableValue("locked"), EncodableValue(wparam == WTS_SESSION_LOCK)}}));
      return 0;
    }
    if (message == kAsyncMessage) {
      std::unique_ptr<AsyncReply> reply(reinterpret_cast<AsyncReply*>(lparam));
      reply->result->Success(reply->value);
      return 0;
    }
    return DefWindowProcW(window, message, wparam, lparam);
  }

  template <typename Job>
  void RunAsync(Job job, std::unique_ptr<Result> result) {
    const HWND target = window_;
    std::thread([target, job, result = std::move(result)]() mutable {
      const HRESULT com = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
      auto* reply = new AsyncReply{std::move(result), job()};
      if (SUCCEEDED(com)) CoUninitialize();
      if (!target || !PostMessageW(target, kAsyncMessage, 0, reinterpret_cast<LPARAM>(reply))) {
        delete reply;
      }
    }).detach();
  }

  void Dispatch(const amc_guard::Event& event) {
    using amc_guard::Event;
    using amc_guard::WideToUtf8;
    EncodableMap args;
    std::string method;
    switch (event.kind) {
      case Event::Kind::kHeld:
        method = "held";
        args = {{EncodableValue("holdId"), EncodableValue(event.hold_id)},
                {EncodableValue("ruleId"), EncodableValue(event.rule_id)},
                {EncodableValue("pid"), EncodableValue(static_cast<int64_t>(event.pid))},
                {EncodableValue("name"), EncodableValue(WideToUtf8(event.name))},
                {EncodableValue("path"), EncodableValue(WideToUtf8(event.path))},
                {EncodableValue("reason"), EncodableValue(event.relock ? "relock" : "launch")}};
        break;
      case Event::Kind::kHoldEnded:
        method = "holdEnded";
        args = {{EncodableValue("holdId"), EncodableValue(event.hold_id)},
                {EncodableValue("reason"), EncodableValue(event.reason)}};
        break;
      case Event::Kind::kRelocked:
        method = "relocked";
        args = {{EncodableValue("ruleId"), EncodableValue(event.rule_id)}};
        break;
      case Event::Kind::kUnprotected:
        method = "unprotected";
        args = {{EncodableValue("ruleId"), EncodableValue(event.rule_id)},
                {EncodableValue("pid"), EncodableValue(static_cast<int64_t>(event.pid))},
                {EncodableValue("path"), EncodableValue(WideToUtf8(event.path))},
                {EncodableValue("reason"), EncodableValue(event.reason)}};
        break;
    }
    channel_->InvokeMethod(method, std::make_unique<EncodableValue>(args));
  }

  void Handle(const flutter::MethodCall<EncodableValue>& call, std::unique_ptr<Result> result) {
    static const EncodableMap kEmpty;
    const auto* map = call.arguments() ? std::get_if<EncodableMap>(call.arguments()) : nullptr;
    const EncodableMap& args = map ? *map : kEmpty;
    const auto& method = call.method_name();

    if (method == "configure") {
      std::vector<amc_guard::Rule> rules;
      if (const auto* list = List(args, "rules")) {
        for (const auto& item : *list) {
          const auto* rule = std::get_if<EncodableMap>(&item);
          if (!rule) continue;
          amc_guard::Rule parsed;
          parsed.id = Text(*rule, "id");
          parsed.exe = amc_guard::Lower(amc_guard::Utf8ToWide(Text(*rule, "exe")));
          parsed.original =
              amc_guard::Lower(amc_guard::Utf8ToWide(Text(*rule, "originalFileName")));
          parsed.product = amc_guard::Lower(amc_guard::Utf8ToWide(Text(*rule, "productName")));
          if (!parsed.id.empty() && (!parsed.exe.empty() || !parsed.original.empty())) {
            rules.push_back(std::move(parsed));
          }
        }
      }
      std::set<std::string> trust_rules;
      if (const auto* list = List(args, "trustRules")) {
        for (const auto& item : *list) {
          if (const auto* id = std::get_if<std::string>(&item)) trust_rules.insert(*id);
        }
      }
      std::set<amc_guard::ProcessKey> trust_processes;
      if (const auto* list = List(args, "trustProcesses")) {
        for (const auto& item : *list) {
          const auto* process = std::get_if<EncodableMap>(&item);
          if (!process) continue;
          trust_processes.insert(amc_guard::ProcessKey{
              static_cast<DWORD>(Int(Find(*process, "pid"))),
              static_cast<ULONGLONG>(Int(Find(*process, "created")))});
        }
      }
      watcher_->Configure(Flag(args, "enabled", false), std::move(rules), std::move(trust_rules),
                          std::move(trust_processes), Flag(args, "ignoreOwnTree", true));
      result->Success();
    } else if (method == "release") {
      result->Success(EncodableValue(watcher_->Release(Int(Find(args, "holdId")))));
    } else if (method == "kill") {
      result->Success(EncodableValue(watcher_->Kill(Int(Find(args, "holdId")))));
    } else if (method == "relock") {
      std::set<std::string> rules;
      if (const auto* list = List(args, "ruleIds")) {
        for (const auto& item : *list) {
          if (const auto* id = std::get_if<std::string>(&item)) rules.insert(*id);
        }
      }
      result->Success(EncodableValue(watcher_->Relock(rules)));
    } else if (method == "status") {
      const auto status = watcher_->Snapshot();
      EncodableList holds;
      for (const auto& hold : status.holds) {
        EncodableList pids;
        for (const DWORD pid : hold.pids) pids.push_back(EncodableValue(static_cast<int64_t>(pid)));
        holds.push_back(EncodableValue(EncodableMap{
            {EncodableValue("holdId"), EncodableValue(hold.id)},
            {EncodableValue("ruleId"), EncodableValue(hold.rule_id)},
            {EncodableValue("pids"), EncodableValue(pids)},
            {EncodableValue("suspended"), EncodableValue(hold.suspended)}}));
      }
      EncodableList unlocked;
      for (const auto& id : status.unlocked) unlocked.push_back(EncodableValue(id));
      EncodableList allowed;
      for (const auto& entry : status.allowed) {
        allowed.push_back(EncodableValue(EncodableMap{
            {EncodableValue("pid"), EncodableValue(static_cast<int64_t>(entry.key.pid))},
            {EncodableValue("created"), EncodableValue(static_cast<int64_t>(entry.key.created))},
            {EncodableValue("ruleId"), EncodableValue(entry.rule_id)}}));
      }
      result->Success(EncodableValue(EncodableMap{
          {EncodableValue("running"), EncodableValue(status.running)},
          {EncodableValue("holds"), EncodableValue(holds)},
          {EncodableValue("unlocked"), EncodableValue(unlocked)},
          {EncodableValue("allowed"), EncodableValue(allowed)}}));
    } else if (method == "serviceRequest") {
      // The App Guard service (Phase 2A). Off the platform thread: a
      // password check there takes a third of a second.
      const std::wstring pipe = amc_guard::Utf8ToWide(Text(args, "pipe"));
      const bool strict = Flag(args, "strict", true);
      const std::string request = Text(args, "request");
      const DWORD timeout = static_cast<DWORD>(Int(Find(args, "timeoutMs")));
      RunAsync(
          [pipe, strict, request, timeout] {
            const auto reply =
                amc_guard::ServiceRequest(pipe, strict, request, timeout > 0 ? timeout : 15000);
            EncodableMap map{{EncodableValue("connected"), EncodableValue(reply.connected)}};
            if (reply.connected) map[EncodableValue("reply")] = EncodableValue(reply.reply);
            if (!reply.error.empty()) map[EncodableValue("error")] = EncodableValue(reply.error);
            return EncodableValue(map);
          },
          std::move(result));
    } else if (method == "serviceState") {
      RunAsync(
          [] {
            const auto state = amc_guard::QueryServiceState();
            return EncodableValue(EncodableMap{
                {EncodableValue("installed"), EncodableValue(state.installed)},
                {EncodableValue("running"), EncodableValue(state.running)}});
          },
          std::move(result));
    } else if (method == "installedApps") {
      RunAsync([] { return AppList(amc_guard::InstalledApps()); }, std::move(result));
    } else if (method == "runningApps") {
      RunAsync([] { return AppList(amc_guard::RunningApps()); }, std::move(result));
    } else if (method == "describe") {
      const std::wstring path = amc_guard::Utf8ToWide(Text(args, "path"));
      RunAsync(
          [path] {
            amc_guard::AppInfo info;
            return amc_guard::DescribeApp(path, &info) ? AppValue(info) : EncodableValue();
          },
          std::move(result));
    } else {
      result->NotImplemented();
    }
  }

  HWND window_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<EncodableValue>> channel_;
  std::unique_ptr<amc_guard::ProcessWatcher> watcher_;
};

}  // namespace

void AmcAppGuardPluginCApiRegisterWithRegistrar(FlutterDesktopPluginRegistrarRef registrar) {
  auto* windows = flutter::PluginRegistrarManager::GetInstance()
                      ->GetRegistrar<flutter::PluginRegistrarWindows>(registrar);
  windows->AddPlugin(std::make_unique<AppGuardPlugin>(windows));
}
