#ifndef AMC_APP_GUARD_SERVICE_ETW_PROCESS_H_
#define AMC_APP_GUARD_SERVICE_ETW_PROCESS_H_

#include <windows.h>

#include <evntrace.h>
#include <evntcons.h>

#include <functional>
#include <string>
#include <thread>
#include <vector>

namespace amc_guard_service {

// A real-time ETW session on Microsoft-Windows-Kernel-Process that calls
// |on_start| for every process start, so the watcher scans at once instead
// of at its next 150 ms tick. Needs administrator or SYSTEM; the scan keeps
// running either way.
class EtwProcessStarts {
 public:
  explicit EtwProcessStarts(std::function<void()> on_start);
  ~EtwProcessStarts();

  EtwProcessStarts(const EtwProcessStarts&) = delete;
  EtwProcessStarts& operator=(const EtwProcessStarts&) = delete;

  bool Start(std::string* error);
  void Stop();

 private:
  static void WINAPI OnEvent(PEVENT_RECORD record);
  // |fast| asks for a millisecond flush timer (Windows 8 and later).
  EVENT_TRACE_PROPERTIES* Properties(bool fast = true);

  std::function<void()> on_start_;
  std::vector<BYTE> properties_;
  TRACEHANDLE session_ = 0;
  TRACEHANDLE trace_ = INVALID_PROCESSTRACE_HANDLE;
  std::thread thread_;
};

}  // namespace amc_guard_service

#endif  // AMC_APP_GUARD_SERVICE_ETW_PROCESS_H_
