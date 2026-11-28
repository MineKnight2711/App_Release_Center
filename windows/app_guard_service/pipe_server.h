#ifndef AMC_APP_GUARD_SERVICE_PIPE_SERVER_H_
#define AMC_APP_GUARD_SERVICE_PIPE_SERVER_H_

#include <windows.h>

#include <atomic>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "guard_core.h"

namespace amc_guard_service {

// \\.\pipe\<name>, message mode: one JSON request, one JSON reply.
//
// Only SYSTEM, Administrators and interactive users may open it, nobody from
// the network, and nobody but the service may add instances, so another
// program cannot sit on the name and collect passwords.
class PipeServer {
 public:
  using Handler = std::function<std::string(const std::string&, const ClientInfo&)>;

  // |console| also lets the current user (the console service's own
  // account) create the pipe's instances.
  PipeServer(std::wstring name, bool console, Handler handler);
  ~PipeServer();

  PipeServer(const PipeServer&) = delete;
  PipeServer& operator=(const PipeServer&) = delete;

  bool Start(std::string* error);
  void Stop();

 private:
  struct Worker {
    std::thread thread;
    std::shared_ptr<std::atomic<bool>> done;
  };

  HANDLE CreateInstance(bool first);
  void Listen(HANDLE first);
  void Serve(HANDLE pipe);
  void Reap(bool all);

  std::wstring path_;
  bool console_;
  Handler handler_;
  PSECURITY_DESCRIPTOR descriptor_ = nullptr;
  HANDLE stop_ = nullptr;
  std::thread listener_;
  std::mutex workers_mutex_;
  std::vector<Worker> workers_;
};

// Pipe name of the installed service, and the console default.
constexpr wchar_t kServicePipeName[] = L"AmcAppGuard";
constexpr wchar_t kConsolePipeName[] = L"AmcAppGuard-console";

}  // namespace amc_guard_service

#endif  // AMC_APP_GUARD_SERVICE_PIPE_SERVER_H_
