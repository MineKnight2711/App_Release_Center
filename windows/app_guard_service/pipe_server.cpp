#include "pipe_server.h"

#include <sddl.h>

#include "process_watcher.h"
#include "util.h"

namespace amc_guard_service {
namespace {

constexpr DWORD kBufferBytes = 64 * 1024;
constexpr size_t kMaxMessageBytes = 8 * 1024 * 1024;
constexpr DWORD kIdleMs = 30 * 1000;
constexpr size_t kMaxClients = 16;

// Interactive users get read, write and attribute rights but not
// FILE_CREATE_PIPE_INSTANCE (FILE_APPEND_DATA), which GENERIC_WRITE would
// include. Network logons are refused outright.
constexpr wchar_t kServiceSddl[] =
    L"D:P(D;;GA;;;NU)(A;;GA;;;SY)(A;;GA;;;BA)(A;;0x12019b;;;IU)";

std::wstring CurrentUserSid() {
  HANDLE token = nullptr;
  if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) return {};
  BYTE buffer[256];
  DWORD size = 0;
  std::wstring sid;
  if (GetTokenInformation(token, TokenUser, buffer, sizeof(buffer), &size)) {
    LPWSTR text = nullptr;
    if (ConvertSidToStringSidW(reinterpret_cast<TOKEN_USER*>(buffer)->User.Sid, &text)) {
      sid = text;
      LocalFree(text);
    }
  }
  CloseHandle(token);
  return sid;
}

enum class Io { kDone, kMore, kFailed };

// Finishes an overlapped call that returned |started|: waits for it (or for
// the stop event, or |timeout|) and reports how it ended.
Io Finish(HANDLE pipe, OVERLAPPED* overlapped, BOOL started, HANDLE stop, DWORD timeout,
          DWORD* bytes) {
  *bytes = 0;
  if (!started) {
    const DWORD error = GetLastError();
    if (error == ERROR_IO_PENDING) {
      const HANDLE handles[2] = {overlapped->hEvent, stop};
      if (WaitForMultipleObjects(2, handles, FALSE, timeout) != WAIT_OBJECT_0) {
        CancelIoEx(pipe, overlapped);
        GetOverlappedResult(pipe, overlapped, bytes, TRUE);
        return Io::kFailed;
      }
    } else if (error != ERROR_MORE_DATA && error != ERROR_PIPE_CONNECTED) {
      return Io::kFailed;
    }
  }
  if (GetOverlappedResult(pipe, overlapped, bytes, FALSE)) return Io::kDone;
  return GetLastError() == ERROR_MORE_DATA ? Io::kMore : Io::kFailed;
}

}  // namespace

PipeServer::PipeServer(std::wstring name, bool console, Handler handler)
    : path_(L"\\\\.\\pipe\\" + name), console_(console), handler_(std::move(handler)) {
  stop_ = CreateEventW(nullptr, TRUE, FALSE, nullptr);
}

PipeServer::~PipeServer() {
  Stop();
  if (descriptor_) LocalFree(descriptor_);
  if (stop_) CloseHandle(stop_);
}

HANDLE PipeServer::CreateInstance(bool first) {
  SECURITY_ATTRIBUTES attributes{sizeof(attributes), descriptor_, FALSE};
  return CreateNamedPipeW(
      path_.c_str(),
      PIPE_ACCESS_DUPLEX | FILE_FLAG_OVERLAPPED | (first ? FILE_FLAG_FIRST_PIPE_INSTANCE : 0),
      PIPE_TYPE_MESSAGE | PIPE_READMODE_MESSAGE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS,
      PIPE_UNLIMITED_INSTANCES, kBufferBytes, kBufferBytes, 0, &attributes);
}

bool PipeServer::Start(std::string* error) {
  std::wstring sddl = kServiceSddl;
  if (console_) {
    const std::wstring user = CurrentUserSid();
    if (!user.empty()) sddl += L"(A;;GA;;;" + user + L")";
  }
  if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(sddl.c_str(), SDDL_REVISION_1,
                                                            &descriptor_, nullptr)) {
    *error = "cannot build the pipe ACL";
    return false;
  }
  // The first instance claims the name; if anything already holds it, refuse
  // to run rather than share it.
  HANDLE first = CreateInstance(true);
  if (first == INVALID_HANDLE_VALUE) {
    *error = "cannot create pipe " + amc_guard::WideToUtf8(path_) + " (error " +
             std::to_string(GetLastError()) + "); is another copy running?";
    return false;
  }
  ResetEvent(stop_);
  listener_ = std::thread([this, first] { Listen(first); });
  Log("listening on %s", amc_guard::WideToUtf8(path_).c_str());
  return true;
}

void PipeServer::Stop() {
  if (!listener_.joinable()) return;
  SetEvent(stop_);
  listener_.join();
  Reap(true);
}

void PipeServer::Reap(bool all) {
  std::vector<Worker> finished;
  {
    std::lock_guard<std::mutex> lock(workers_mutex_);
    for (auto it = workers_.begin(); it != workers_.end();) {
      if (all || it->done->load()) {
        finished.push_back(std::move(*it));
        it = workers_.erase(it);
      } else {
        ++it;
      }
    }
  }
  for (auto& worker : finished) {
    if (worker.thread.joinable()) worker.thread.join();
  }
}

void PipeServer::Listen(HANDLE listening) {
  HANDLE connected_event = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  while (listening != INVALID_HANDLE_VALUE) {
    OVERLAPPED overlapped{};
    overlapped.hEvent = connected_event;
    ResetEvent(connected_event);
    const BOOL started = ConnectNamedPipe(listening, &overlapped);
    const DWORD error = started ? ERROR_SUCCESS : GetLastError();
    bool connected = started || error == ERROR_PIPE_CONNECTED;
    if (!connected && error == ERROR_IO_PENDING) {
      SetLastError(ERROR_IO_PENDING);
      DWORD bytes = 0;
      connected = Finish(listening, &overlapped, FALSE, stop_, INFINITE, &bytes) == Io::kDone;
    }
    if (WaitForSingleObject(stop_, 0) == WAIT_OBJECT_0) {
      CloseHandle(listening);
      break;
    }
    if (!connected) {
      DisconnectNamedPipe(listening);
      continue;
    }
    // Make the next instance before handing this one over, so the name
    // never goes away while the service runs.
    HANDLE next = CreateInstance(false);
    while (next == INVALID_HANDLE_VALUE && WaitForSingleObject(stop_, 200) == WAIT_TIMEOUT) {
      next = CreateInstance(false);
    }
    Reap(false);
    bool accepted = false;
    {
      std::lock_guard<std::mutex> lock(workers_mutex_);
      if (workers_.size() < kMaxClients) {
        Worker worker;
        worker.done = std::make_shared<std::atomic<bool>>(false);
        auto done = worker.done;
        worker.thread = std::thread([this, listening, done] {
          Serve(listening);
          done->store(true);
        });
        workers_.push_back(std::move(worker));
        accepted = true;
      }
    }
    if (!accepted) {
      DisconnectNamedPipe(listening);
      CloseHandle(listening);
    }
    listening = next;
  }
  CloseHandle(connected_event);
}

void PipeServer::Serve(HANDLE pipe) {
  ClientInfo client;
  GetNamedPipeClientProcessId(pipe, &client.pid);
  GetNamedPipeClientSessionId(pipe, &client.session);
  if (HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, client.pid)) {
    FILETIME created{}, exited{}, kernel{}, user{};
    if (GetProcessTimes(process, &created, &exited, &kernel, &user)) {
      client.created =
          (static_cast<ULONGLONG>(created.dwHighDateTime) << 32) | created.dwLowDateTime;
    }
    client.image = amc_guard::ProcessPath(process);
    CloseHandle(process);
  }

  HANDLE io_event = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  std::vector<char> buffer(kBufferBytes);
  while (true) {
    std::string request;
    bool complete = false;
    while (!complete) {
      OVERLAPPED overlapped{};
      overlapped.hEvent = io_event;
      ResetEvent(io_event);
      DWORD bytes = 0;
      const BOOL started = ReadFile(pipe, buffer.data(), kBufferBytes, nullptr, &overlapped);
      const Io io = Finish(pipe, &overlapped, started, stop_, kIdleMs, &bytes);
      if (io == Io::kFailed) {
        request.clear();
        break;
      }
      complete = io == Io::kDone;
      request.append(buffer.data(), bytes);
      if (request.size() > kMaxMessageBytes) {
        request.clear();
        break;
      }
    }
    if (!complete) break;
    std::string reply = handler_(request, client);
    // The request may carry the password.
    SecureZeroMemory(request.data(), request.size());

    OVERLAPPED overlapped{};
    overlapped.hEvent = io_event;
    ResetEvent(io_event);
    DWORD written = 0;
    const BOOL started =
        WriteFile(pipe, reply.data(), static_cast<DWORD>(reply.size()), nullptr, &overlapped);
    if (Finish(pipe, &overlapped, started, stop_, kIdleMs, &written) != Io::kDone) break;
  }
  CloseHandle(io_event);
  DisconnectNamedPipe(pipe);
  CloseHandle(pipe);
}

}  // namespace amc_guard_service
