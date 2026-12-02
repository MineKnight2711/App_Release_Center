// amc_app_guard_service.exe: App Guard's lock as a LocalSystem service.
//
//   (no arguments)        run under the service control manager
//   --console [options]   run in this console as the current user, no install
//       --data <dir>      settings directory (default %TEMP%\amc_app_guard_console)
//       --pipe <name>     pipe name (default AmcAppGuard-console)
//       --amc <exe>       app_management_center.exe for the prompt
//                         (default: beside this exe)
//       --prompt-timeout-seconds <n>   instead of 120, for smoke tests
//   --self-test           Argon2id vectors, including the 64 MiB one
//   --reset-password      forget the App Guard password and switch the guard
//                         off; administrators only, with the service stopped
//
// Native code here stays ASCII: Vietnamese text lives in AMC's Dart side.

#include <windows.h>
#include <wtsapi32.h>

#include <cstdio>
#include <memory>
#include <string>
#include <thread>

#include "argon2.h"
#include "etw_process.h"
#include "guard_core.h"
#include "guard_store.h"
#include "phone_crypto.h"
#include "pipe_server.h"
#include "process_watcher.h"
#include "util.h"

namespace {

using namespace amc_guard_service;

constexpr wchar_t kServiceName[] = L"AmcAppGuard";
constexpr wchar_t kSessionWindowClass[] = L"AmcAppGuardConsoleSession";

SERVICE_STATUS_HANDLE g_status_handle = nullptr;
SERVICE_STATUS g_status{};
HANDLE g_stop = nullptr;
GuardCore* g_core = nullptr;

void ReportStatus(DWORD state, DWORD exit_code = NO_ERROR, DWORD wait_hint = 0) {
  static DWORD checkpoint = 1;
  g_status.dwServiceType = SERVICE_WIN32_OWN_PROCESS;
  g_status.dwCurrentState = state;
  g_status.dwWaitHint = wait_hint;
  if (exit_code != NO_ERROR) {
    g_status.dwWin32ExitCode = ERROR_SERVICE_SPECIFIC_ERROR;
    g_status.dwServiceSpecificExitCode = exit_code;
  } else {
    g_status.dwWin32ExitCode = NO_ERROR;
    g_status.dwServiceSpecificExitCode = 0;
  }
  g_status.dwControlsAccepted =
      state == SERVICE_RUNNING
          ? SERVICE_ACCEPT_STOP | SERVICE_ACCEPT_SHUTDOWN | SERVICE_ACCEPT_SESSIONCHANGE
          : 0;
  g_status.dwCheckPoint =
      (state == SERVICE_RUNNING || state == SERVICE_STOPPED) ? 0 : checkpoint++;
  if (g_status_handle) SetServiceStatus(g_status_handle, &g_status);
}

DWORD WINAPI ServiceControl(DWORD control, DWORD event_type, LPVOID event_data, LPVOID) {
  switch (control) {
    case SERVICE_CONTROL_STOP:
    case SERVICE_CONTROL_SHUTDOWN:
      ReportStatus(SERVICE_STOP_PENDING, NO_ERROR, 10000);
      SetEvent(g_stop);
      return NO_ERROR;
    case SERVICE_CONTROL_SESSIONCHANGE:
      if (g_core && event_data) {
        const auto* note = static_cast<WTSSESSION_NOTIFICATION*>(event_data);
        g_core->OnSessionChange(event_type, note->dwSessionId);
      }
      return NO_ERROR;
    case SERVICE_CONTROL_INTERROGATE:
      return NO_ERROR;
    default:
      return ERROR_CALL_NOT_IMPLEMENTED;
  }
}

struct Running {
  std::unique_ptr<GuardCore> core;
  std::unique_ptr<EtwProcessStarts> etw;
  std::unique_ptr<PipeServer> pipe;
};

// Core first, then process-start events, then the pipe; stopped the other
// way round.
bool StartAll(const CoreSettings& settings, const std::wstring& pipe_name, Running* running,
              std::string* error) {
  running->core = std::make_unique<GuardCore>(settings);
  if (!running->core->Start(error)) return false;
  GuardCore* core = running->core.get();
  running->etw = std::make_unique<EtwProcessStarts>([core] { core->WakeWatcher(); });
  std::string etw_error;
  if (running->etw->Start(&etw_error)) {
    core->SetEtwRunning(true);
    Log("process-start events on (ETW)");
  } else {
    Log("process-start events off, scanning only: %s", etw_error.c_str());
    running->etw.reset();
  }
  running->pipe = std::make_unique<PipeServer>(
      pipe_name, settings.console,
      [core](const std::string& request, const ClientInfo& client) {
        return core->Handle(request, client);
      });
  return running->pipe->Start(error);
}

void StopAll(Running* running) {
  if (running->pipe) running->pipe->Stop();
  if (running->etw) running->etw->Stop();
  if (running->core) running->core->Stop();
  running->pipe.reset();
  running->etw.reset();
  running->core.reset();
}

void WINAPI ServiceMain(DWORD, LPWSTR*) {
  g_status_handle = RegisterServiceCtrlHandlerExW(kServiceName, ServiceControl, nullptr);
  if (!g_status_handle) return;
  ReportStatus(SERVICE_START_PENDING, NO_ERROR, 10000);

  CoreSettings settings;
  settings.console = false;
  settings.data_directory = DefaultServiceDataDirectory();
  settings.pipe_name = kServicePipeName;
  {
    // Read before the core takes the directory over.
    GuardStore probe(settings.data_directory, false);
    settings.amc_path = probe.InstalledAmcPath();
  }
  SetLogFile(JoinPath(settings.data_directory, L"service.log"));
  Log("starting; AMC at '%s'", amc_guard::WideToUtf8(settings.amc_path).c_str());

  Running running;
  std::string error;
  if (!StartAll(settings, kServicePipeName, &running, &error)) {
    Log("cannot start: %s", error.c_str());
    g_core = nullptr;
    StopAll(&running);
    ReportStatus(SERVICE_STOPPED, 1);
    return;
  }
  g_core = running.core.get();
  ReportStatus(SERVICE_RUNNING);
  WaitForSingleObject(g_stop, INFINITE);
  g_core = nullptr;
  StopAll(&running);
  ReportStatus(SERVICE_STOPPED);
}

// ---- console mode -----------------------------------------------------------

BOOL WINAPI ConsoleControl(DWORD) {
  SetEvent(g_stop);
  return TRUE;
}

// A message-only window for screen lock and unlock, as the in-process
// watcher in AMC uses.
LRESULT CALLBACK SessionWindowProc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
  if (message == WM_WTSSESSION_CHANGE && g_core) {
    g_core->OnSessionChange(static_cast<DWORD>(wparam), static_cast<DWORD>(lparam));
    return 0;
  }
  return DefWindowProcW(window, message, wparam, lparam);
}

void SessionWindowLoop(DWORD* thread_id) {
  WNDCLASSEXW window_class{};
  window_class.cbSize = sizeof(window_class);
  window_class.lpfnWndProc = SessionWindowProc;
  window_class.hInstance = GetModuleHandleW(nullptr);
  window_class.lpszClassName = kSessionWindowClass;
  RegisterClassExW(&window_class);
  HWND window = CreateWindowExW(0, kSessionWindowClass, L"", 0, 0, 0, 0, 0, HWND_MESSAGE,
                                nullptr, window_class.hInstance, nullptr);
  if (window) WTSRegisterSessionNotification(window, NOTIFY_FOR_THIS_SESSION);
  MSG message;
  PeekMessageW(&message, nullptr, WM_USER, WM_USER, PM_NOREMOVE);
  *thread_id = GetCurrentThreadId();
  while (GetMessageW(&message, nullptr, 0, 0) > 0) DispatchMessageW(&message);
  if (window) {
    WTSUnRegisterSessionNotification(window);
    DestroyWindow(window);
  }
}

std::wstring Argument(int argc, wchar_t** argv, const wchar_t* name) {
  for (int i = 1; i + 1 < argc; ++i) {
    if (wcscmp(argv[i], name) == 0) return argv[i + 1];
  }
  return {};
}

bool HasFlag(int argc, wchar_t** argv, const wchar_t* name) {
  for (int i = 1; i < argc; ++i) {
    if (wcscmp(argv[i], name) == 0) return true;
  }
  return false;
}

int RunConsole(int argc, wchar_t** argv) {
  CoreSettings settings;
  settings.console = true;
  settings.data_directory = Argument(argc, argv, L"--data");
  if (settings.data_directory.empty()) {
    wchar_t temp[MAX_PATH + 1] = {};
    GetTempPathW(MAX_PATH, temp);
    settings.data_directory = JoinPath(temp, L"amc_app_guard_console");
  }
  settings.pipe_name = Argument(argc, argv, L"--pipe");
  if (settings.pipe_name.empty()) settings.pipe_name = kConsolePipeName;
  settings.amc_path = Argument(argc, argv, L"--amc");
  if (settings.amc_path.empty()) {
    settings.amc_path = JoinPath(DirectoryOf(ExecutablePath()), L"app_management_center.exe");
  }
  const std::wstring timeout = Argument(argc, argv, L"--prompt-timeout-seconds");
  if (!timeout.empty()) {
    const unsigned long seconds = wcstoul(timeout.c_str(), nullptr, 10);
    if (seconds >= 5 && seconds <= 3600) settings.prompt_timeout_ms = seconds * 1000ULL;
  }
  Log("console mode: data '%s', pipe '%s', AMC '%s'",
      amc_guard::WideToUtf8(settings.data_directory).c_str(),
      amc_guard::WideToUtf8(settings.pipe_name).c_str(),
      amc_guard::WideToUtf8(settings.amc_path).c_str());

  SetConsoleCtrlHandler(ConsoleControl, TRUE);
  Running running;
  std::string error;
  if (!StartAll(settings, settings.pipe_name, &running, &error)) {
    Log("cannot start: %s", error.c_str());
    StopAll(&running);
    return 1;
  }
  g_core = running.core.get();
  DWORD window_thread = 0;
  std::thread sessions([&window_thread] { SessionWindowLoop(&window_thread); });
  Log("running; Ctrl+C to stop");
  WaitForSingleObject(g_stop, INFINITE);
  for (int i = 0; i < 100 && window_thread == 0; ++i) Sleep(10);
  if (window_thread) PostThreadMessageW(window_thread, WM_QUIT, 0, 0);
  sessions.join();
  g_core = nullptr;
  StopAll(&running);
  return 0;
}

bool PipeAnswers(const std::wstring& name) {
  const std::wstring path = L"\\\\.\\pipe\\" + name;
  return WaitNamedPipeW(path.c_str(), 200) || GetLastError() == ERROR_SEM_TIMEOUT;
}

int ResetPassword(int argc, wchar_t** argv) {
  std::wstring directory = Argument(argc, argv, L"--data");
  if (directory.empty()) directory = DefaultServiceDataDirectory();
  if (PipeAnswers(kServicePipeName)) {
    fprintf(stderr, "The App Guard service is running. Stop it first.\n");
    return 3;
  }
  GuardStore store(directory, false);
  GuardConfig config;
  if (!store.LoadConfig(&config)) {
    fprintf(stderr, "No App Guard settings in %s.\n", amc_guard::WideToUtf8(directory).c_str());
    return 2;
  }
  config.has_credential = false;
  config.credential = Credential();
  config.enabled = false;
  config.failures = 0;
  config.lock_remaining_ms = 0;
  if (!store.SaveConfig(config)) {
    fprintf(stderr, "Cannot write the settings (administrator rights needed).\n");
    return 4;
  }
  printf("App Guard password cleared and the guard switched off. Set a new one in AMC.\n");
  return 0;
}

int SelfTest() {
  const ULONGLONG start = GetTickCount64();
  const bool ok = Argon2SelfTest(true);
  printf("Argon2id self-test: %s (%llu ms)\n", ok ? "passed" : "FAILED",
         static_cast<unsigned long long>(GetTickCount64() - start));
  Json parsed;
  const bool json_ok =
      Json::Parse("{\"a\":[1,-2,130000000000000000,\"x\\u00e9\\ud83d\\ude00\"],\"b\":true}",
                  &parsed) &&
      parsed["a"].Items().size() == 4 && parsed["a"].Items()[2].AsInt() == 130000000000000000LL &&
      parsed["a"].Items()[3].AsString() == "x\xC3\xA9\xF0\x9F\x98\x80" && parsed["b"].AsBool() &&
      !Json::Parse("{\"a\":1,}", &parsed);
  printf("JSON self-test: %s\n", json_ok ? "passed" : "FAILED");
  bool lockout_ok = LockoutMs(4) == 0 && LockoutMs(5) == 30000 && LockoutMs(6) == 60000 &&
                    LockoutMs(9) == 480000 && LockoutMs(10) == 900000 &&
                    LockoutMs(40) == 900000;
  printf("Lockout schedule: %s\n", lockout_ok ? "passed" : "FAILED");
  const bool phone_ok = PhoneCryptoSelfTest(true);
  return ok && json_ok && lockout_ok && phone_ok ? 0 : 1;
}

}  // namespace

int wmain(int argc, wchar_t** argv) {
  g_stop = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  if (HasFlag(argc, argv, L"--self-test")) return SelfTest();
  if (HasFlag(argc, argv, L"--reset-password")) return ResetPassword(argc, argv);
  if (HasFlag(argc, argv, L"--console")) return RunConsole(argc, argv);
  if (HasFlag(argc, argv, L"--help") || HasFlag(argc, argv, L"/?")) {
    printf("amc_app_guard_service.exe [--console [--data DIR] [--pipe NAME] [--amc EXE]] "
           "[--self-test] [--reset-password]\n");
    return 0;
  }
  SERVICE_TABLE_ENTRYW table[] = {{const_cast<LPWSTR>(kServiceName), ServiceMain},
                                  {nullptr, nullptr}};
  if (!StartServiceCtrlDispatcherW(table)) {
    if (GetLastError() == ERROR_FAILED_SERVICE_CONTROLLER_CONNECT) {
      fprintf(stderr,
              "This is the App Guard service. Install it with install_app_guard.ps1, "
              "or try it with --console.\n");
    }
    return 1;
  }
  return 0;
}
