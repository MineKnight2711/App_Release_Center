#include "service_client.h"

#include <vector>

namespace amc_guard {
namespace {

constexpr DWORD kChunk = 64 * 1024;
constexpr size_t kMaxReply = 8 * 1024 * 1024;

class Handle {
 public:
  explicit Handle(HANDLE handle = nullptr) : handle_(handle) {}
  ~Handle() {
    if (handle_ && handle_ != INVALID_HANDLE_VALUE) CloseHandle(handle_);
  }
  Handle(const Handle&) = delete;
  Handle& operator=(const Handle&) = delete;
  HANDLE get() const { return handle_; }
  bool valid() const { return handle_ && handle_ != INVALID_HANDLE_VALUE; }

 private:
  HANDLE handle_;
};

enum class Io { kDone, kMore, kFailed };

// The process the service control manager started as AmcAppGuard, or 0.
DWORD ServiceProcessId() {
  DWORD pid = 0;
  SC_HANDLE manager = OpenSCManagerW(nullptr, nullptr, SC_MANAGER_CONNECT);
  if (!manager) return 0;
  SC_HANDLE service = OpenServiceW(manager, L"AmcAppGuard", SERVICE_QUERY_STATUS);
  if (service) {
    SERVICE_STATUS_PROCESS status{};
    DWORD needed = 0;
    if (QueryServiceStatusEx(service, SC_STATUS_PROCESS_INFO, reinterpret_cast<LPBYTE>(&status),
                             sizeof(status), &needed) &&
        status.dwCurrentState == SERVICE_RUNNING) {
      pid = status.dwProcessId;
    }
    CloseServiceHandle(service);
  }
  CloseServiceHandle(manager);
  return pid;
}

Io Finish(HANDLE pipe, OVERLAPPED* overlapped, BOOL started, ULONGLONG deadline, DWORD* bytes) {
  *bytes = 0;
  if (!started) {
    const DWORD error = GetLastError();
    if (error == ERROR_IO_PENDING) {
      const ULONGLONG now = GetTickCount64();
      const DWORD wait = deadline > now ? static_cast<DWORD>(deadline - now) : 0;
      if (WaitForSingleObject(overlapped->hEvent, wait) != WAIT_OBJECT_0) {
        CancelIoEx(pipe, overlapped);
        GetOverlappedResult(pipe, overlapped, bytes, TRUE);
        return Io::kFailed;
      }
    } else if (error != ERROR_MORE_DATA) {
      return Io::kFailed;
    }
  }
  if (GetOverlappedResult(pipe, overlapped, bytes, FALSE)) return Io::kDone;
  return GetLastError() == ERROR_MORE_DATA ? Io::kMore : Io::kFailed;
}

}  // namespace

ServiceReply ServiceRequest(const std::wstring& pipe_name, bool strict,
                            const std::string& request, DWORD timeout_ms) {
  ServiceReply result;
  const std::wstring path = L"\\\\.\\pipe\\" + pipe_name;
  const ULONGLONG deadline = GetTickCount64() + timeout_ms;
  // No FILE_APPEND_DATA (that is FILE_CREATE_PIPE_INSTANCE on a pipe, which
  // the service does not grant), and identification only: the server may
  // learn who is calling but never act as them.
  const DWORD access =
      FILE_READ_DATA | FILE_WRITE_DATA | FILE_READ_ATTRIBUTES | FILE_WRITE_ATTRIBUTES | SYNCHRONIZE;
  HANDLE raw = INVALID_HANDLE_VALUE;
  for (int attempt = 0; attempt < 3; ++attempt) {
    raw = CreateFileW(path.c_str(), access, 0, nullptr, OPEN_EXISTING,
                      FILE_FLAG_OVERLAPPED | SECURITY_SQOS_PRESENT | SECURITY_IDENTIFICATION,
                      nullptr);
    if (raw != INVALID_HANDLE_VALUE) break;
    const DWORD error = GetLastError();
    if (error != ERROR_PIPE_BUSY) {
      result.error = error == ERROR_FILE_NOT_FOUND ? "not_running"
                     : error == ERROR_ACCESS_DENIED ? "access_denied"
                                                    : "open_failed:" + std::to_string(error);
      return result;
    }
    WaitNamedPipeW(path.c_str(), 1000);
  }
  Handle pipe(raw);
  if (!pipe.valid()) {
    result.error = "busy";
    return result;
  }

  // Strict: the other end must be the process Windows started as the
  // AmcAppGuard service, not merely something in session 0 (a user's own
  // scheduled task can run there). Otherwise: this session or a service.
  ULONG server_pid = 0;
  ULONG server_session = 0xFFFFFFFF;
  DWORD own_session = 0;
  ProcessIdToSessionId(GetCurrentProcessId(), &own_session);
  const bool trusted =
      GetNamedPipeServerProcessId(pipe.get(), &server_pid) &&
      GetNamedPipeServerSessionId(pipe.get(), &server_session) &&
      (strict ? server_pid != 0 && server_pid == ServiceProcessId()
              : server_session == 0 || server_session == own_session);
  if (!trusted) {
    result.error = "untrusted_server";
    return result;
  }

  DWORD mode = PIPE_READMODE_MESSAGE;
  if (!SetNamedPipeHandleState(pipe.get(), &mode, nullptr, nullptr)) {
    result.error = "mode_failed";
    return result;
  }

  Handle event(CreateEventW(nullptr, TRUE, FALSE, nullptr));
  OVERLAPPED overlapped{};
  overlapped.hEvent = event.get();
  DWORD bytes = 0;
  BOOL started = WriteFile(pipe.get(), request.data(), static_cast<DWORD>(request.size()), nullptr,
                           &overlapped);
  if (Finish(pipe.get(), &overlapped, started, deadline, &bytes) != Io::kDone) {
    result.error = "write_failed";
    return result;
  }

  std::vector<char> buffer(kChunk);
  std::string reply;
  while (true) {
    overlapped = OVERLAPPED{};
    overlapped.hEvent = event.get();
    ResetEvent(event.get());
    started = ReadFile(pipe.get(), buffer.data(), kChunk, nullptr, &overlapped);
    const Io io = Finish(pipe.get(), &overlapped, started, deadline, &bytes);
    if (io == Io::kFailed) {
      result.error = GetTickCount64() >= deadline ? "timeout" : "read_failed";
      return result;
    }
    reply.append(buffer.data(), bytes);
    if (reply.size() > kMaxReply) {
      result.error = "too_large";
      return result;
    }
    if (io == Io::kDone) break;
  }
  result.connected = true;
  result.reply = std::move(reply);
  return result;
}

ServiceState QueryServiceState() {
  ServiceState state;
  SC_HANDLE manager = OpenSCManagerW(nullptr, nullptr, SC_MANAGER_CONNECT);
  if (!manager) return state;
  SC_HANDLE service = OpenServiceW(manager, L"AmcAppGuard", SERVICE_QUERY_STATUS);
  if (service) {
    state.installed = true;
    SERVICE_STATUS status{};
    if (QueryServiceStatus(service, &status)) state.running = status.dwCurrentState == SERVICE_RUNNING;
    CloseServiceHandle(service);
  } else {
    // Present but not ours to query still counts as installed.
    state.installed = GetLastError() != ERROR_SERVICE_DOES_NOT_EXIST;
  }
  CloseServiceHandle(manager);
  return state;
}

}  // namespace amc_guard
