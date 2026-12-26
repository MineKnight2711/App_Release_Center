#include "flutter_window.h"

#include <algorithm>
#include <dwmapi.h>
#include <flutter_windows.h>
#include <optional>
#include <shellapi.h>
#include <wtsapi32.h>
#include <flutter/standard_method_codec.h>
#include <flutter/method_result_functions.h>
#include <amc_app_guard/amc_app_guard_plugin_c_api.h>
#include <thread>
#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {
using Value = flutter::EncodableValue;
constexpr UINT kTray = WM_APP + 70;
constexpr UINT kRestore = WM_APP + 71;
// An elevated installer script finished; lparam is an ElevatedReply.
constexpr UINT kElevatedDone = WM_APP + 72;

struct ElevatedReply {
  std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result;
  DWORD exit_code = 0;
};
const UINT kTaskbarCreated = RegisterWindowMessage(L"TaskbarCreated");

std::wstring ExecutableDirectory() {
  wchar_t path[32768] = {};
  const DWORD length = GetModuleFileNameW(nullptr, path, 32768);
  if (length == 0 || length >= 32768) return {};
  const std::wstring executable(path, length);
  const size_t separator = executable.find_last_of(L"\\/");
  return separator == std::wstring::npos ? std::wstring() : executable.substr(0, separator);
}
#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif
#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif
#ifndef DWMWA_BORDER_COLOR
#define DWMWA_BORDER_COLOR 34
#endif
#ifndef DWMWA_CAPTION_COLOR
#define DWMWA_CAPTION_COLOR 35
#endif
#ifndef DWMWA_TEXT_COLOR
#define DWMWA_TEXT_COLOR 36
#endif

COLORREF ArgbToColorRef(uint32_t argb) {
  const BYTE r = static_cast<BYTE>((argb >> 16) & 0xFF);
  const BYTE g = static_cast<BYTE>((argb >> 8) & 0xFF);
  const BYTE b = static_cast<BYTE>(argb & 0xFF);
  return RGB(r, g, b);
}

uint32_t ReadUint32FromMap(const flutter::EncodableMap& map, const char* key, uint32_t fallback) {
  const auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return fallback;
  if (const auto* narrow = std::get_if<int32_t>(&it->second)) {
    return static_cast<uint32_t>(*narrow);
  }
  if (const auto* wide = std::get_if<int64_t>(&it->second)) {
    return static_cast<uint32_t>(*wide);
  }
  return fallback;
}

bool ReadBoolFromMap(const flutter::EncodableMap& map, const char* key, bool fallback) {
  const auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return fallback;
  if (const auto* flag = std::get_if<bool>(&it->second)) return *flag;
  return fallback;
}
constexpr wchar_t kGoldWidgetRegKey[] = L"Software\\AMC\\GoldWidget";

bool LoadGoldWidgetOrigin(int* out_x, int* out_y) {
  DWORD raw_x = 0, raw_y = 0, size_x = sizeof(DWORD), size_y = sizeof(DWORD);
  if (RegGetValueW(HKEY_CURRENT_USER, kGoldWidgetRegKey, L"X", RRF_RT_REG_DWORD,
                   nullptr, &raw_x, &size_x) == ERROR_SUCCESS &&
      RegGetValueW(HKEY_CURRENT_USER, kGoldWidgetRegKey, L"Y", RRF_RT_REG_DWORD,
                   nullptr, &raw_y, &size_y) == ERROR_SUCCESS) {
    *out_x = static_cast<int>(static_cast<int32_t>(raw_x));
    *out_y = static_cast<int>(static_cast<int32_t>(raw_y));
    return true;
  }
  return false;
}

void SaveGoldWidgetOrigin(int x, int y) {
  const DWORD raw_x = static_cast<DWORD>(static_cast<int32_t>(x));
  const DWORD raw_y = static_cast<DWORD>(static_cast<int32_t>(y));
  RegSetKeyValueW(HKEY_CURRENT_USER, kGoldWidgetRegKey, L"X", REG_DWORD, &raw_x, sizeof(DWORD));
  RegSetKeyValueW(HKEY_CURRENT_USER, kGoldWidgetRegKey, L"Y", REG_DWORD, &raw_y, sizeof(DWORD));
}

bool TopmostFromSnapshot(const flutter::EncodableValue& snapshot) {
  const auto* map = std::get_if<flutter::EncodableMap>(&snapshot);
  if (!map) return true;
  const auto it = map->find(flutter::EncodableValue("topmost"));
  if (it == map->end()) return true;
  if (const auto* flag = std::get_if<bool>(&it->second)) return *flag;
  return true;
}
}

FlutterWindow::FlutterWindow(const flutter::DartProject& project, FlutterWindow* main,
                             bool guard_prompt, bool standalone_prompt, bool gold_widget)
    : project_(project),
      is_guard_prompt_(guard_prompt || standalone_prompt),
      standalone_prompt_(standalone_prompt),
      is_gold_widget_(gold_widget),
      main_(main) {}
FlutterWindow::~FlutterWindow() { OnDestroy(); }

namespace {
// A background process may not take the foreground on its own. Sharing the
// current foreground thread's input state for a moment is the documented
// way to be allowed to, so the password field gets the keyboard without the
// person clicking it first.
void TakeForeground(HWND window, HWND focus) {
  HWND foreground = GetForegroundWindow();
  const DWORD self = GetCurrentThreadId();
  const DWORD other = foreground ? GetWindowThreadProcessId(foreground, nullptr) : 0;
  const bool attach = other != 0 && other != self && AttachThreadInput(other, self, TRUE);
  SetForegroundWindow(window);
  BringWindowToTop(window);
  SetActiveWindow(window);
  // The keyboard goes to the Flutter view, not the frame around it.
  if (focus) SetFocus(focus);
  if (attach) AttachThreadInput(other, self, FALSE);
  if (GetForegroundWindow() != window) {
    FLASHWINFO flash{sizeof(flash), window, FLASHW_ALL | FLASHW_TIMERNOFG, 0, 0};
    FlashWindowEx(&flash);
  }
}

int64_t HoldIdOf(const flutter::EncodableValue& snapshot) {
  const auto* map = std::get_if<flutter::EncodableMap>(&snapshot);
  if (!map) return 0;
  const auto it = map->find(flutter::EncodableValue("holdId"));
  if (it == map->end()) return 0;
  if (const auto* narrow = std::get_if<int32_t>(&it->second)) return *narrow;
  if (const auto* wide = std::get_if<int64_t>(&it->second)) return *wide;
  return 0;
}
}  // namespace

void FlutterWindow::ShowGuardPrompt() {
  const HWND window = GetHandle();
  if (!window) return;
  RECT rect{};
  GetWindowRect(window, &rect);
  const int width = rect.right - rect.left;
  const int height = rect.bottom - rect.top;
  int x = rect.left, y = rect.top;
  if (!guard_visible_) {
    // Centre on the monitor the person is working on.
    POINT cursor{};
    GetCursorPos(&cursor);
    MONITORINFO info{};
    info.cbSize = sizeof(info);
    GetMonitorInfo(MonitorFromPoint(cursor, MONITOR_DEFAULTTONEAREST), &info);
    x = info.rcWork.left + ((info.rcWork.right - info.rcWork.left) - width) / 2;
    y = info.rcWork.top + ((info.rcWork.bottom - info.rcWork.top) - height) / 3;
  }
  SetWindowPos(window, HWND_TOPMOST, x, y, width, height, SWP_SHOWWINDOW);
  guard_visible_ = true;
  TakeForeground(window, flutter_controller_ ? flutter_controller_->view()->GetNativeWindow()
                                            : nullptr);
  if (guard_) guard_->InvokeMethod("focus", nullptr);
}

void FlutterWindow::HideGuardPrompt() {
  guard_snapshot_ = Value();
  if (guard_popup_) {
    guard_popup_->guard_visible_ = false;
    ShowWindow(guard_popup_->GetHandle(), SW_HIDE);
  }
}

// The prompt window's side: ready/rendered come from its Dart, and a typed
// password is passed through to the main engine, which alone may check it.
void FlutterWindow::SetUpGuardPrompt() {
  guard_ = std::make_unique<flutter::MethodChannel<Value>>(
      flutter_controller_->engine()->messenger(), "amc/app_guard_prompt",
      &flutter::StandardMethodCodec::GetInstance());
  guard_->SetMethodCallHandler([this](const auto& call, auto result) {
    const auto& method = call.method_name();
    const Value args = call.arguments() ? *call.arguments() : Value();
    if (method == "ready") {
      guard_ready_ = true;
      result->Success(main_->guard_snapshot_);
      return;
    }
    if (method == "rendered") {
      if (!std::holds_alternative<std::monostate>(main_->guard_snapshot_)) ShowGuardPrompt();
      result->Success();
      return;
    }
    if (method == "submit" && main_->guard_) {
      auto reply = std::shared_ptr<flutter::MethodResult<Value>>(result.release());
      main_->guard_->InvokeMethod(
          "submit", std::make_unique<Value>(args),
          std::make_unique<flutter::MethodResultFunctions<Value>>(
              [reply](const Value* value) {
                if (value) reply->Success(*value); else reply->Success();
              },
              [reply](const std::string& code, const std::string& message, const Value*) {
                reply->Error(code, message);
              },
              [reply]() { reply->NotImplemented(); }));
      return;
    }
    if (method == "cancel" && main_->guard_) {
      main_->HideGuardPrompt();
      main_->guard_->InvokeMethod("cancel", std::make_unique<Value>(args));
      result->Success();
      return;
    }
    result->NotImplemented();
  });
}

// The service's prompt, its own process: Dart asks the service over the pipe
// and tells this window when to show itself and when to go.
void FlutterWindow::SetUpStandalonePrompt() {
  const HWND window = GetHandle();
  const LONG_PTR style = GetWindowLongPtr(window, GWL_STYLE);
  SetWindowLongPtr(window, GWL_STYLE, style & ~(WS_MAXIMIZEBOX | WS_MINIMIZEBOX | WS_THICKFRAME));
  SetWindowPos(window, nullptr, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_FRAMECHANGED);
  guard_ = std::make_unique<flutter::MethodChannel<Value>>(
      flutter_controller_->engine()->messenger(), "amc/app_guard_prompt",
      &flutter::StandardMethodCodec::GetInstance());
  guard_->SetMethodCallHandler([this](const auto& call, auto result) {
    const auto& method = call.method_name();
    if (method == "rendered") {
      ShowGuardPrompt();
      result->Success();
      return;
    }
    if (method == "close") {
      closing_ = true;
      result->Success();
      PostMessage(GetHandle(), WM_CLOSE, 0, 0);
      return;
    }
    result->NotImplemented();
  });
}

void FlutterWindow::RunElevatedScript(
    const std::wstring& script, const std::wstring& arguments, bool wait,
    std::unique_ptr<flutter::MethodResult<Value>> result) {
  const std::wstring directory = ExecutableDirectory();
  if (directory.empty()) {
    result->Error("installer_path", "Cannot resolve the application directory.");
    return;
  }
  const std::wstring path = directory + L"\\" + script;
  // Fixed ASCII script names.
  std::string name;
  for (const wchar_t c : script) name.push_back(static_cast<char>(c));
  if (GetFileAttributesW(path.c_str()) == INVALID_FILE_ATTRIBUTES) {
    result->Error("installer_missing", name + " is missing beside the app.");
    return;
  }
  const std::wstring parameters =
      L"-NoProfile -ExecutionPolicy Bypass -File \"" + path + L"\" -Elevated" + arguments;
  SHELLEXECUTEINFOW execute = {};
  execute.cbSize = sizeof(execute);
  execute.fMask = SEE_MASK_NOCLOSEPROCESS;
  execute.hwnd = GetHandle();
  execute.lpVerb = L"runas";
  execute.lpFile = L"powershell.exe";
  execute.lpParameters = parameters.c_str();
  execute.nShow = SW_SHOWNORMAL;
  if (!ShellExecuteExW(&execute)) {
    const DWORD error = GetLastError();
    result->Error(error == ERROR_CANCELLED ? "uac_cancelled" : "installer_launch",
                  error == ERROR_CANCELLED
                      ? "Administrator approval was cancelled."
                      : "Cannot start " + name + " (Windows error " + std::to_string(error) + ").");
    return;
  }
  if (!wait || execute.hProcess == nullptr) {
    if (execute.hProcess != nullptr) CloseHandle(execute.hProcess);
    result->Success();
    return;
  }
  // Answer with the script's exit code once it is done, off this thread.
  auto* reply = new ElevatedReply{std::move(result), 0};
  const HWND target = GetHandle();
  const HANDLE process = execute.hProcess;
  std::thread([target, process, reply]() {
    WaitForSingleObject(process, INFINITE);
    GetExitCodeProcess(process, &reply->exit_code);
    CloseHandle(process);
    if (!PostMessage(target, kElevatedDone, 0, reinterpret_cast<LPARAM>(reply))) delete reply;
  }).detach();
}

// The main window's side: Dart shows and hides the prompt.
void FlutterWindow::SetUpGuardHost() {
  guard_ = std::make_unique<flutter::MethodChannel<Value>>(
      flutter_controller_->engine()->messenger(), "amc/app_guard_prompt",
      &flutter::StandardMethodCodec::GetInstance());
  guard_->SetMethodCallHandler([this](const auto& call, auto result) {
    const auto& method = call.method_name();
    if (method == "show") {
      guard_snapshot_ = call.arguments() ? *call.arguments() : Value();
      if (!guard_popup_) {
        auto prompt_project = project_;
        prompt_project.set_dart_entrypoint_arguments({"--app-guard-prompt"});
        guard_popup_ = std::make_unique<FlutterWindow>(prompt_project, this, true);
        if (!guard_popup_->Create(L"AMC \u00b7 Kho\u00e1 \u1ee9ng d\u1ee5ng", Point(200, 200),
                                  Size(460, 290))) {
          guard_popup_.reset();
          result->Error("window", "Cannot create the App Guard prompt");
          return;
        }
        guard_popup_->SetQuitOnClose(false);
        const HWND prompt = guard_popup_->GetHandle();
        const LONG_PTR style = GetWindowLongPtr(prompt, GWL_STYLE);
        SetWindowLongPtr(prompt, GWL_STYLE,
                         style & ~(WS_MAXIMIZEBOX | WS_MINIMIZEBOX | WS_THICKFRAME));
        SetWindowPos(prompt, nullptr, 0, 0, 0, 0,
                     SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_FRAMECHANGED);
      } else if (guard_popup_->guard_ready_ && guard_popup_->guard_) {
        guard_popup_->guard_->InvokeMethod("snapshot", std::make_unique<Value>(guard_snapshot_));
      }
      result->Success();
      return;
    }
    if (method == "hide") {
      HideGuardPrompt();
      result->Success();
      return;
    }
    result->NotImplemented();
  });
}

void FlutterWindow::ShowGoldWidget() {
  if (!main_ || main_->session_locked_ ||
      std::holds_alternative<std::monostate>(main_->gold_widget_snapshot_)) {
    return;
  }
  const HWND window = GetHandle();
  if (!window) return;
  gold_widget_topmost_ = TopmostFromSnapshot(main_->gold_widget_snapshot_);

  RECT rect{};
  GetWindowRect(window, &rect);
  int x = rect.left;
  int y = rect.top;
  HMONITOR monitor = MonitorFromWindow(
      main_->GetHandle() ? main_->GetHandle() : window, MONITOR_DEFAULTTONEAREST);
  if (!gold_widget_positioned_) {
    int saved_x = 0, saved_y = 0;
    if (LoadGoldWidgetOrigin(&saved_x, &saved_y)) {
      x = saved_x;
      y = saved_y;
      const POINT pt{x, y};
      monitor = MonitorFromPoint(pt, MONITOR_DEFAULTTONEAREST);
    } else {
      MONITORINFO work{};
      work.cbSize = sizeof(work);
      GetMonitorInfo(monitor, &work);
      const double init_scale = FlutterDesktopGetDpiForMonitor(monitor) / 96.0;
      const int init_w = static_cast<int>(318 * init_scale);
      const int margin = static_cast<int>(20 * init_scale);
      x = work.rcWork.right - init_w - margin;
      y = work.rcWork.top + margin;
    }
    gold_widget_positioned_ = true;
  } else {
    monitor = MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST);
  }

  MONITORINFO info{};
  info.cbSize = sizeof(info);
  GetMonitorInfo(monitor, &info);
  const double scale = FlutterDesktopGetDpiForMonitor(monitor) / 96.0;
  const int width = std::min(static_cast<int>(318 * scale),
                             static_cast<int>(info.rcWork.right - info.rcWork.left));
  const int height = std::min(static_cast<int>(192 * scale),
                              static_cast<int>(info.rcWork.bottom - info.rcWork.top));
  x = std::clamp(x, static_cast<int>(info.rcWork.left),
                 static_cast<int>(info.rcWork.right) - width);
  y = std::clamp(y, static_cast<int>(info.rcWork.top),
                 static_cast<int>(info.rcWork.bottom) - height);
  SetWindowPos(window, gold_widget_topmost_ ? HWND_TOPMOST : HWND_NOTOPMOST,
               x, y, width, height, SWP_NOACTIVATE | SWP_SHOWWINDOW);
  RECT client = GetClientArea();
  if (flutter_controller_ && flutter_controller_->view()) {
    MoveWindow(flutter_controller_->view()->GetNativeWindow(), client.left, client.top,
               client.right - client.left, client.bottom - client.top, TRUE);
  }
}

void FlutterWindow::HideGoldWidget() {
  gold_widget_snapshot_ = Value();
  if (gold_widget_popup_) {
    ShowWindow(gold_widget_popup_->GetHandle(), SW_HIDE);
  }
}

void FlutterWindow::SetUpGoldWidget() {
  // Register the MethodChannel handler FIRST, before any Win32 style or DWM
  // calls: in AOT Release builds the Dart UI isolate starts on its own thread
  // in <1ms and invokes "ready" while the main thread is still inside OnCreate.
  gold_widget_ = std::make_unique<flutter::MethodChannel<Value>>(
      flutter_controller_->engine()->messenger(), "amc/gold_widget",
      &flutter::StandardMethodCodec::GetInstance());
  gold_widget_->SetMethodCallHandler([this](const auto& call, auto result) {
    const auto& method = call.method_name();
    const Value args = call.arguments() ? *call.arguments() : Value();
    if (method == "ready") {
      gold_widget_ready_ = true;
      result->Success(main_->gold_widget_snapshot_);
      ShowGoldWidget();
      if (flutter_controller_) flutter_controller_->ForceRedraw();
      return;
    }
    if (method == "rendered") {
      gold_widget_ready_ = true;
      // Dart sends this after painting every snapshot. A visible widget has
      // already presented that frame and does not need a second redraw.
      if (!IsWindowVisible(GetHandle())) ShowGoldWidget();
      result->Success();
      return;
    }
    if (method == "startDrag") {
      ReleaseCapture();
      SendMessage(GetHandle(), WM_NCLBUTTONDOWN, HTCAPTION, 0);
      RECT rect{};
      if (GetWindowRect(GetHandle(), &rect)) {
        SaveGoldWidgetOrigin(rect.left, rect.top);
      }
      result->Success();
      return;
    }
    if (method == "action" && main_->gold_widget_) {
      main_->gold_widget_->InvokeMethod("action", std::make_unique<Value>(args));
      result->Success();
      return;
    }
    result->NotImplemented();
  });

  const HWND window = GetHandle();
  SetWindowLongPtr(window, GWL_STYLE, WS_POPUP | WS_CLIPCHILDREN | WS_CLIPSIBLINGS);
  const LONG_PTR ex_style = GetWindowLongPtr(window, GWL_EXSTYLE);
  SetWindowLongPtr(window, GWL_EXSTYLE, (ex_style | WS_EX_TOOLWINDOW) & ~WS_EX_APPWINDOW);
  const DWORD corner_round = 2;  // DWMWCP_ROUND on Windows 11+.
  DwmSetWindowAttribute(window, DWMWA_WINDOW_CORNER_PREFERENCE,
                        &corner_round, sizeof(corner_round));
  SetWindowPos(window, nullptr, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
}

void FlutterWindow::SetUpGoldWidgetHost() {
  gold_widget_ = std::make_unique<flutter::MethodChannel<Value>>(
      flutter_controller_->engine()->messenger(), "amc/gold_widget",
      &flutter::StandardMethodCodec::GetInstance());
  gold_widget_->SetMethodCallHandler([this](const auto& call, auto result) {
    const auto& method = call.method_name();
    if (method == "show") {
      gold_widget_snapshot_ = call.arguments() ? *call.arguments() : Value();
      if (!gold_widget_popup_) {
        auto widget_project = project_;
        widget_project.set_dart_entrypoint_arguments({"--gold-widget-window"});
        gold_widget_popup_ = std::make_unique<FlutterWindow>(
            widget_project, this, false, false, true);
        if (!gold_widget_popup_->Create(L"AMC \u00b7 Gi\u00e1 v\u00e0ng & x\u0103ng",
                                        Point(120, 120), Size(318, 192))) {
          gold_widget_popup_.reset();
          result->Error("window", "Cannot create the Gold Price widget window");
          return;
        }
        gold_widget_popup_->SetQuitOnClose(false);
      } else if (gold_widget_popup_->gold_widget_) {
        const bool was_visible =
            IsWindowVisible(gold_widget_popup_->GetHandle()) != FALSE;
        // A new price only changes Dart content. Avoid resizing and repainting
        // the native child unless visibility or the window level changed.
        if (!was_visible || gold_widget_popup_->gold_widget_topmost_ !=
                                TopmostFromSnapshot(gold_widget_snapshot_)) {
          gold_widget_popup_->ShowGoldWidget();
        }
        gold_widget_popup_->gold_widget_->InvokeMethod(
            "snapshot", std::make_unique<Value>(gold_widget_snapshot_));
        if (!was_visible && gold_widget_popup_->flutter_controller_) {
          gold_widget_popup_->flutter_controller_->ForceRedraw();
        }
      }
      result->Success();
      return;
    }
    if (method == "hide") {
      HideGoldWidget();
      result->Success();
      return;
    }
    if (method == "state") {
      const HWND widget_hwnd =
          gold_widget_popup_ ? gold_widget_popup_->GetHandle() : nullptr;
      RECT rect{};
      if (widget_hwnd) GetWindowRect(widget_hwnd, &rect);
      const LONG_PTR ex =
          widget_hwnd ? GetWindowLongPtr(widget_hwnd, GWL_EXSTYLE) : 0;
      result->Success(Value(flutter::EncodableMap{
          {Value("created"), Value(gold_widget_popup_ != nullptr)},
          {Value("ready"),
           Value(gold_widget_popup_ && gold_widget_popup_->gold_widget_ready_)},
          {Value("visible"),
           Value(widget_hwnd != nullptr && IsWindowVisible(widget_hwnd) != FALSE)},
          {Value("topmost"), Value((ex & WS_EX_TOPMOST) != 0)},
          {Value("width"), Value(static_cast<int32_t>(rect.right - rect.left))},
          {Value("height"), Value(static_cast<int32_t>(rect.bottom - rect.top))},
      }));
      return;
    }
    result->NotImplemented();
  });
}

bool FlutterWindow::SetTray(bool enabled) {
  NOTIFYICONDATA data{};
  data.cbSize = sizeof(data);
  data.hWnd = GetHandle();
  data.uID = 1;
  data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  data.uCallbackMessage = kTray;
  HICON tray_icon = static_cast<HICON>(LoadImageW(
      GetModuleHandle(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
      GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON),
      LR_DEFAULTCOLOR | LR_SHARED));
  if (!tray_icon) {
    tray_icon = LoadIconW(GetModuleHandle(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  }
  data.hIcon = tray_icon;
  wcscpy_s(data.szTip, L"App Management Center");
  if (enabled && !tray_added_) tray_added_ = Shell_NotifyIcon(NIM_ADD, &data) != FALSE;
  if (!enabled && tray_added_) { Shell_NotifyIcon(NIM_DELETE, &data); tray_added_ = false; }
  return !enabled || tray_added_;
}

void FlutterWindow::RestoreMain() {
  ShowWindow(GetHandle(), IsIconic(GetHandle()) ? SW_RESTORE : SW_SHOW);
  SetForegroundWindow(GetHandle());
}

void FlutterWindow::ShowReminder() {
  if (!main_ || !popup_ready_ || main_->session_locked_ || std::holds_alternative<std::monostate>(main_->snapshot_)) return;
  const HWND window = GetHandle();
  // Clamp to the current work area, including after a monitor is removed.
  RECT rect{}; GetWindowRect(window, &rect);
  MONITORINFO info{}; info.cbSize = sizeof(info);
  GetMonitorInfo(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), &info);
  const int width = std::min(static_cast<int>(rect.right - rect.left), static_cast<int>(info.rcWork.right - info.rcWork.left));
  const int height = std::min(static_cast<int>(rect.bottom - rect.top), static_cast<int>(info.rcWork.bottom - info.rcWork.top));
  const int x = std::clamp(static_cast<int>(rect.left), static_cast<int>(info.rcWork.left), static_cast<int>(info.rcWork.right) - width);
  const int y = std::clamp(static_cast<int>(rect.top), static_cast<int>(info.rcWork.top), static_cast<int>(info.rcWork.bottom) - height);
  SetWindowPos(window, topmost_ ? HWND_TOPMOST : HWND_NOTOPMOST, x, y, width, height, SWP_NOACTIVATE | SWP_SHOWWINDOW);
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) return false;
  const RECT frame = GetClientArea();
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(frame.right - frame.left, frame.bottom - frame.top, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) return false;
  if (standalone_prompt_) {
    // Only the App Guard plugin: it carries the pipe to the service.
    AmcAppGuardPluginCApiRegisterWithRegistrar(
        flutter_controller_->engine()->GetRegistrarForPlugin("AmcAppGuardPluginCApi"));
    SetChildContent(flutter_controller_->view()->GetNativeWindow(), true);
    SetUpStandalonePrompt();
    flutter_controller_->ForceRedraw();
    return true;
  }
  if (is_gold_widget_) {
    SetUpGoldWidget();
    SetChildContent(flutter_controller_->view()->GetNativeWindow(), false);
    flutter_controller_->ForceRedraw();
    return true;
  }
  // Popup is a renderer only. It needs no Firebase, SQLite, webview or other plugins.
  if (!main_) RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow(), main_ == nullptr);
  if (is_guard_prompt_) {
    SetUpGuardPrompt();
    flutter_controller_->ForceRedraw();
    return true;
  }
  reminders_ = std::make_unique<flutter::MethodChannel<Value>>(flutter_controller_->engine()->messenger(),
      "amc/plan_reminders", &flutter::StandardMethodCodec::GetInstance());
  reminders_->SetMethodCallHandler([this](const auto& call, auto result) {
    const auto& method = call.method_name();
    const Value args = call.arguments() ? *call.arguments() : Value();
    if (main_) {
      if (method == "ready") { popup_ready_ = true; result->Success(main_->snapshot_); return; }
      if (method == "rendered") {
        ShowReminder();
        main_->reminders_->InvokeMethod("presented", std::make_unique<Value>(args));
        result->Success(); return;
      }
      if (method == "topmost") {
        topmost_ = std::get<bool>(args); ShowReminder(); result->Success(); return;
      }
      if (method == "action") {
        auto reply = std::shared_ptr<flutter::MethodResult<Value>>(result.release());
        main_->reminders_->InvokeMethod("action", std::make_unique<Value>(args),
          std::make_unique<flutter::MethodResultFunctions<Value>>(
            [reply](const Value* value) { if (value) reply->Success(*value); else reply->Success(); },
            [reply](const std::string& code, const std::string& message, const Value*) { reply->Error(code, message); },
            [reply]() { reply->NotImplemented(); }));
        return;
      }
    } else {
      if (method == "show") {
        snapshot_ = args;
        if (!popup_) {
          auto popup_project = project_;
          popup_project.set_dart_entrypoint_arguments({"--plan-reminder-window"});
          popup_ = std::make_unique<FlutterWindow>(popup_project, this);
          if (!popup_->Create(L"Plan Studio - Nhac hen", Point(80, 80), Size(720, 540))) {
            popup_.reset(); result->Error("window", "Cannot create reminder window"); return;
          }
          popup_->SetQuitOnClose(false);
        } else if (popup_->popup_ready_) {
          popup_->reminders_->InvokeMethod("snapshot", std::make_unique<Value>(snapshot_));
        }
        result->Success(); return;
      }
      if (method == "hide") {
        snapshot_ = Value();
        if (popup_) ShowWindow(popup_->GetHandle(), SW_HIDE);
        result->Success(); return;
      }
      if (method == "restore") { RestoreMain(); result->Success(); return; }
      if (method == "background") {
        const bool enabled = std::get<bool>(args);
        if (!SetTray(enabled)) { result->Error("tray", "Cannot create system tray icon"); return; }
        background_ = enabled;
        result->Success(); return;
      }

    }
    result->NotImplemented();
  });
  if (!main_) {
    background_channel_ = std::make_unique<flutter::MethodChannel<Value>>(
      flutter_controller_->engine()->messenger(), "amc/background", &flutter::StandardMethodCodec::GetInstance());
    background_channel_->SetMethodCallHandler([this](const auto& call, auto result) {
      const auto method = call.method_name();
      if (method == "configure") {
        const auto* args = call.arguments() ? std::get_if<flutter::EncodableMap>(call.arguments()) : nullptr;
        if (!args) { result->Error("arguments", "Expected configuration"); return; }
        const auto enabled = args->find(Value("enabled"));
        const bool requested = enabled != args->end() && std::get<bool>(enabled->second);
        if (!SetTray(requested)) { result->Error("tray", "Cannot create AMC tray"); return; }
        background_ = requested;
        if (!requested && !IsWindowVisible(GetHandle())) RestoreMain();
        result->Success(); return;
      }
      if (method == "restore") { RestoreMain(); result->Success(); return; }
      if (method == "quitNow") { quitting_ = true; background_ = false; result->Success(); PostMessage(GetHandle(), WM_CLOSE, 0, 0); return; }
      result->NotImplemented();
    });
    windows_ = std::make_unique<flutter::MethodChannel<Value>>(
        flutter_controller_->engine()->messenger(), "amc/windows",
        &flutter::StandardMethodCodec::GetInstance());
    windows_->SetMethodCallHandler([this](const auto& call, auto result) {
      const auto& method = call.method_name();
      // Fixed scripts beside the exe; Dart never passes a path.
      if (method == "installRemoteUnlock") {
        RunElevatedScript(L"install_remote_unlock.ps1", L"", false, std::move(result));
      } else if (method == "installAppGuard") {
        RunElevatedScript(L"install_app_guard.ps1", L"", true, std::move(result));
      } else if (method == "uninstallAppGuard") {
        RunElevatedScript(L"uninstall_app_guard.ps1", L"", true, std::move(result));
      } else if (method == "resetAppGuardPassword") {
        RunElevatedScript(L"install_app_guard.ps1", L" -ResetPassword", true, std::move(result));
      } else {
        result->NotImplemented();
      }
    });
    SetUpWindowChrome();
    SetUpGuardHost();
    SetUpGoldWidgetHost();
    WTSRegisterSessionNotification(GetHandle(), NOTIFY_FOR_THIS_SESSION);
    flutter_controller_->engine()->SetNextFrameCallback([this]() { Show(); });
  }
  flutter_controller_->ForceRedraw();
  return true;
}

void FlutterWindow::SetUpWindowChrome() {
  const HWND hwnd = GetHandle();
  if (!hwnd || !flutter_controller_) return;

  custom_chrome_ = true;
  SetUseSystemTheme(false);

  // Keep native drop shadow and Windows 11 rounded corners while removing the
  // default OS caption via WM_NCCALCSIZE.
  const MARGINS margins{0, 0, 1, 0};
  DwmExtendFrameIntoClientArea(hwnd, &margins);
  const DWORD corner_preference = 2;  // DWMWCP_ROUND
  DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE,
                        &corner_preference, sizeof(corner_preference));
  ApplyWindowChromeTheme();
  SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
  ApplyWindowIcon(hwnd);

  window_chrome_ = std::make_unique<flutter::MethodChannel<Value>>(
      flutter_controller_->engine()->messenger(), "amc/window_chrome",
      &flutter::StandardMethodCodec::GetInstance());
  window_chrome_->SetMethodCallHandler([this](const auto& call, auto result) {
    const HWND window = GetHandle();
    const auto& method = call.method_name();
    auto parse_theme = [this](const flutter::EncodableValue* raw_args) {
      if (!raw_args) return;
      const auto* map = std::get_if<flutter::EncodableMap>(raw_args);
      if (!map) return;
      chrome_is_dark_ = ReadBoolFromMap(*map, "isDark", chrome_is_dark_);
      chrome_bg_color_ = ReadUint32FromMap(*map, "backgroundColor", chrome_bg_color_);
      chrome_caption_color_ = ReadUint32FromMap(*map, "captionColor", chrome_caption_color_);
      chrome_border_color_ = ReadUint32FromMap(*map, "borderColor", chrome_border_color_);
      chrome_text_color_ = ReadUint32FromMap(*map, "textColor", chrome_text_color_);
      ApplyWindowChromeTheme();
    };

    if (method == "initialize") {
      parse_theme(call.arguments());
      const bool maximized = window && IsZoomed(window) != FALSE;
      const bool focused = window && GetForegroundWindow() == window;
      last_chrome_maximized_ = maximized;
      last_chrome_focused_ = focused;
      chrome_state_emitted_ = true;
      result->Success(Value(flutter::EncodableMap{
          {Value("supported"), Value(true)},
          {Value("maximized"), Value(maximized)},
          {Value("fullScreen"), Value(false)},
          {Value("focused"), Value(focused)},
      }));
      return;
    }
    if (method == "applyTheme") {
      parse_theme(call.arguments());
      result->Success();
      return;
    }
    if (method == "startDrag") {
      if (window) {
        ReleaseCapture();
        SendMessage(window, WM_NCLBUTTONDOWN, HTCAPTION, 0);
      }
      result->Success();
      return;
    }
    if (method == "minimize") {
      if (window) ShowWindow(window, SW_MINIMIZE);
      result->Success();
      return;
    }
    if (method == "toggleMaximize") {
      if (window) {
        ShowWindow(window, IsZoomed(window) ? SW_RESTORE : SW_MAXIMIZE);
        EmitWindowChromeState(true);
      }
      result->Success();
      return;
    }
    if (method == "close") {
      if (window) PostMessage(window, WM_CLOSE, 0, 0);
      result->Success();
      return;
    }
    if (method == "showSystemMenu") {
      if (window) {
        HMENU menu = GetSystemMenu(window, FALSE);
        if (menu) {
          const bool zoomed = IsZoomed(window) != FALSE;
          EnableMenuItem(menu, SC_RESTORE, MF_BYCOMMAND | (zoomed ? MF_ENABLED : MF_GRAYED));
          EnableMenuItem(menu, SC_MOVE, MF_BYCOMMAND | (zoomed ? MF_GRAYED : MF_ENABLED));
          EnableMenuItem(menu, SC_SIZE, MF_BYCOMMAND | (zoomed ? MF_GRAYED : MF_ENABLED));
          EnableMenuItem(menu, SC_MAXIMIZE, MF_BYCOMMAND | (zoomed ? MF_GRAYED : MF_ENABLED));
          POINT pt{};
          GetCursorPos(&pt);
          const UINT cmd = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON,
                                          pt.x, pt.y, 0, window, nullptr);
          if (cmd != 0) {
            PostMessage(window, WM_SYSCOMMAND, cmd, 0);
          }
        }
      }
      result->Success();
      return;
    }
    result->NotImplemented();
  });
}

void FlutterWindow::ApplyWindowChromeTheme() {
  const HWND hwnd = GetHandle();
  if (!hwnd) return;
  const BOOL dark = chrome_is_dark_ ? TRUE : FALSE;
  DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark, sizeof(dark));
  const COLORREF border = ArgbToColorRef(chrome_border_color_);
  const COLORREF caption = ArgbToColorRef(chrome_caption_color_);
  const COLORREF text = ArgbToColorRef(chrome_text_color_);
  // Windows 11+ attributes; harmlessly ignored on Windows 10.
  DwmSetWindowAttribute(hwnd, DWMWA_BORDER_COLOR, &border, sizeof(border));
  DwmSetWindowAttribute(hwnd, DWMWA_CAPTION_COLOR, &caption, sizeof(caption));
  DwmSetWindowAttribute(hwnd, DWMWA_TEXT_COLOR, &text, sizeof(text));
}

void FlutterWindow::EmitWindowChromeState(bool force) {
  const HWND hwnd = GetHandle();
  if (!hwnd || !window_chrome_ || !custom_chrome_) return;
  const bool maximized = IsZoomed(hwnd) != FALSE;
  const bool focused = GetForegroundWindow() == hwnd;
  if (!force && chrome_state_emitted_ &&
      last_chrome_maximized_ == maximized &&
      last_chrome_focused_ == focused) {
    return;
  }
  chrome_state_emitted_ = true;
  last_chrome_maximized_ = maximized;
  last_chrome_focused_ = focused;
  window_chrome_->InvokeMethod(
      "stateChanged",
      std::make_unique<Value>(flutter::EncodableMap{
          {Value("maximized"), Value(maximized)},
          {Value("fullScreen"), Value(false)},
          {Value("focused"), Value(focused)},
      }));
}

void FlutterWindow::OnDestroy() {
  if (!main_) { SetTray(false); WTSUnRegisterSessionNotification(GetHandle()); }
  popup_.reset();
  guard_popup_.reset();
  gold_widget_popup_.reset();
  if (guard_) { guard_->SetMethodCallHandler(nullptr); guard_.reset(); }
  if (gold_widget_) { gold_widget_->SetMethodCallHandler(nullptr); gold_widget_.reset(); }
  if (background_channel_) { background_channel_->SetMethodCallHandler(nullptr); background_channel_.reset(); }
  if (windows_) { windows_->SetMethodCallHandler(nullptr); windows_.reset(); }
  if (window_chrome_) { window_chrome_->SetMethodCallHandler(nullptr); window_chrome_.reset(); }
  if (reminders_) { reminders_->SetMethodCallHandler(nullptr); reminders_.reset(); }
  flutter_controller_.reset();
  Win32Window::OnDestroy();
}

LRESULT FlutterWindow::MessageHandler(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) noexcept {
  if (standalone_prompt_) {
    // Closing the prompt is Cancel: Dart tells the service, then asks to go.
    // A second close goes at once, and the service ends a launch it never
    // heard back about.
    if (message == WM_CLOSE && !closing_ && !close_requested_ && guard_) {
      close_requested_ = true;
      guard_->InvokeMethod("closeRequested", nullptr);
      return 0;
    }
    if (flutter_controller_) {
      auto result = flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam, lparam);
      if (result) return *result;
    }
    return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
  }
  if (!main_ && message == kElevatedDone) {
    std::unique_ptr<ElevatedReply> reply(reinterpret_cast<ElevatedReply*>(lparam));
    reply->result->Success(Value(static_cast<int64_t>(reply->exit_code)));
    return 0;
  }
  if (!main_ && custom_chrome_) {
    if (message == WM_NCCALCSIZE && wparam == TRUE) {
      auto* params = reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam);
      if (IsZoomed(hwnd)) {
        HMONITOR monitor = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
        MONITORINFO mi{};
        mi.cbSize = sizeof(mi);
        if (GetMonitorInfo(monitor, &mi)) {
          params->rgrc[0] = mi.rcWork;
          // Preserve 1px hover edge when an auto-hide taskbar occupies the monitor.
          if (mi.rcWork.left == mi.rcMonitor.left &&
              mi.rcWork.top == mi.rcMonitor.top &&
              mi.rcWork.right == mi.rcMonitor.right &&
              mi.rcWork.bottom == mi.rcMonitor.bottom) {
            params->rgrc[0].bottom -= 1;
          }
        }
      }
      return 0;
    }
    if (message == WM_NCHITTEST) {
      if (!IsZoomed(hwnd)) {
        const int x = static_cast<short>(LOWORD(lparam));
        const int y = static_cast<short>(HIWORD(lparam));
        RECT wr{};
        GetWindowRect(hwnd, &wr);
        const UINT dpi = FlutterDesktopGetDpiForMonitor(
            MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST));
        const int border = std::max(6, static_cast<int>(6 * dpi / 96));
        const bool left = x >= wr.left && x < wr.left + border;
        const bool right = x < wr.right && x >= wr.right - border;
        const bool top = y >= wr.top && y < wr.top + border;
        const bool bottom = y < wr.bottom && y >= wr.bottom - border;
        if (top && left) return HTTOPLEFT;
        if (top && right) return HTTOPRIGHT;
        if (bottom && left) return HTBOTTOMLEFT;
        if (bottom && right) return HTBOTTOMRIGHT;
        if (top) return HTTOP;
        if (bottom) return HTBOTTOM;
        if (left) return HTLEFT;
        if (right) return HTRIGHT;
      }
      return HTCLIENT;
    }
    if (message == WM_ERASEBKGND) {
      HDC hdc = reinterpret_cast<HDC>(wparam);
      if (hdc) {
        RECT rc{};
        GetClientRect(hwnd, &rc);
        HBRUSH brush = CreateSolidBrush(ArgbToColorRef(chrome_bg_color_));
        FillRect(hdc, &rc, brush);
        DeleteObject(brush);
      }
      return 1;
    }
    if (message == WM_DWMCOLORIZATIONCOLORCHANGED) {
      ApplyWindowChromeTheme();
      return 0;
    }
    if (message == WM_SIZE && wparam != SIZE_MINIMIZED) {
      EmitWindowChromeState();
    }
    if (message == WM_ACTIVATE) {
      const bool focused = LOWORD(wparam) != WA_INACTIVE;
      if (window_chrome_ && (!chrome_state_emitted_ || last_chrome_focused_ != focused)) {
        chrome_state_emitted_ = true;
        last_chrome_focused_ = focused;
        last_chrome_maximized_ = IsZoomed(hwnd) != FALSE;
        window_chrome_->InvokeMethod(
            "stateChanged",
            std::make_unique<Value>(flutter::EncodableMap{
                {Value("maximized"), Value(last_chrome_maximized_)},
                {Value("fullScreen"), Value(false)},
                {Value("focused"), Value(focused)},
            }));
      }
    }
  }
  if (message == WM_CLOSE) {
    if (main_ && is_guard_prompt_) {
      // Closing the prompt is a Cancel: the frozen app is ended.
      const int64_t hold = HoldIdOf(main_->guard_snapshot_);
      main_->HideGuardPrompt();
      if (hold != 0 && main_->guard_) {
        main_->guard_->InvokeMethod("cancel", std::make_unique<Value>(flutter::EncodableMap{
            {Value("holdId"), Value(hold)}}));
      }
      return 0;
    }
    if (main_ && is_gold_widget_) {
      main_->HideGoldWidget();
      if (main_->gold_widget_) {
        main_->gold_widget_->InvokeMethod("closed", nullptr);
      }
      return 0;
    }
    if (main_) {
      if (reminders_) reminders_->InvokeMethod("dismiss", nullptr);
      return 0;
    }
    if (background_ && tray_added_) { ShowWindow(hwnd, SW_HIDE); return 0; }
    if (!quitting_ && background_channel_) {
      if (!quit_requested_) {
        quit_requested_ = true;
        auto finish = [this, hwnd]() { quitting_ = true; PostMessage(hwnd, WM_CLOSE, 0, 0); };
        // Dart answers false when App Guard's password was not given: stay
        // open, and back in the tray if that is where the quit came from.
        auto veto = [this]() {
          quit_requested_ = false;
          background_ = restore_background_ && tray_added_;
          restore_background_ = false;
        };
        background_channel_->InvokeMethod("quit", nullptr,
          std::make_unique<flutter::MethodResultFunctions<Value>>(
            [finish, veto](const Value* value) {
              if (value && std::holds_alternative<bool>(*value) && !std::get<bool>(*value)) {
                veto();
                return;
              }
              finish();
            },
            [finish](const std::string&, const std::string&, const Value*) { finish(); }, finish));
      }
      return 0;
    }
  }
  if (!main_ && message == kRestore) { RestoreMain(); return 0; }
  if (!main_ && message == kTaskbarCreated && background_) { tray_added_ = false; if (!SetTray(true)) RestoreMain(); return 0; }
  if (!main_ && message == kTray) {
    if (lparam == WM_LBUTTONDBLCLK) RestoreMain();
    if (lparam == WM_RBUTTONUP) {
      HMENU menu = CreatePopupMenu();
      AppendMenu(menu, MF_STRING, 1, L"Mo App Management Center");
      AppendMenu(menu, MF_STRING, 2, L"Hom nay");
      AppendMenu(menu, MF_STRING, 3, L"Tam ngung / Tiep tuc nhac");
      AppendMenu(menu, MF_SEPARATOR, 0, nullptr);
      AppendMenu(menu, MF_STRING, 4, L"Thoat hoan toan");
      POINT point; GetCursorPos(&point); SetForegroundWindow(hwnd);
      const int selected = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, point.x, point.y, 0, hwnd, nullptr);
      DestroyMenu(menu);
      if (selected == 1) RestoreMain();
      if (selected == 2) { RestoreMain(); reminders_->InvokeMethod("today", nullptr); }
      if (selected == 3) reminders_->InvokeMethod("pause", nullptr);
      if (selected == 4) {
        restore_background_ = background_;
        background_ = false;
        PostMessage(hwnd, WM_CLOSE, 0, 0);
      }
    }
    return 0;
  }
  if (!main_ && message == WM_WTSSESSION_CHANGE) {
    if (wparam == WTS_SESSION_LOCK) {
      session_locked_ = true;
      if (popup_) ShowWindow(popup_->GetHandle(), SW_HIDE);
      if (gold_widget_popup_) ShowWindow(gold_widget_popup_->GetHandle(), SW_HIDE);
    }
    if (wparam == WTS_SESSION_UNLOCK) {
      session_locked_ = false;
      reminders_->InvokeMethod("wake", nullptr);
      if (gold_widget_popup_ &&
          !std::holds_alternative<std::monostate>(gold_widget_snapshot_)) {
        gold_widget_popup_->ShowGoldWidget();
      }
    }
  }
  if (!main_ && (message == WM_TIMECHANGE || (message == WM_POWERBROADCAST && (wparam == PBT_APMRESUMEAUTOMATIC || wparam == PBT_APMRESUMESUSPEND)))) {
    reminders_->InvokeMethod("wake", nullptr);
  }
  if (main_ && is_gold_widget_ && message == WM_EXITSIZEMOVE) {
    RECT rect{};
    if (GetWindowRect(hwnd, &rect)) SaveGoldWidgetOrigin(rect.left, rect.top);
  }
  if (main_ && message == WM_DISPLAYCHANGE) {
    if (IsWindowVisible(hwnd)) {
      if (is_gold_widget_) ShowGoldWidget();
      else if (!is_guard_prompt_) ShowReminder();
    }
  }
  if (flutter_controller_) {
    auto result = flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam, lparam);
    if (result) return *result;
  }
  if (message == WM_FONTCHANGE && flutter_controller_) flutter_controller_->engine()->ReloadSystemFonts();
  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
