#include "etw_process.h"

#include <cstring>

#include "util.h"

#ifndef EVENT_TRACE_USE_MS_FLUSH_TIMER
#define EVENT_TRACE_USE_MS_FLUSH_TIMER 0x00000010
#endif

namespace amc_guard_service {
namespace {

// Microsoft-Windows-Kernel-Process
constexpr GUID kKernelProcess = {
    0x22fb2cd6, 0x0e7b, 0x422b, {0xa0, 0xc7, 0x2f, 0xad, 0x1f, 0xd0, 0xe7, 0x16}};
constexpr ULONGLONG kProcessKeyword = 0x10;  // WINEVENT_KEYWORD_PROCESS
constexpr USHORT kProcessStart = 1;
constexpr wchar_t kSessionName[] = L"AMC-AppGuard-ProcessStart";
// Real-time buffers are delivered when full or when this timer fires; a
// process start is one small event, so the timer is what sets the latency.
constexpr ULONG kFlushMs = 50;

}  // namespace

EtwProcessStarts::EtwProcessStarts(std::function<void()> on_start)
    : on_start_(std::move(on_start)) {}

EtwProcessStarts::~EtwProcessStarts() { Stop(); }

EVENT_TRACE_PROPERTIES* EtwProcessStarts::Properties(bool fast) {
  const size_t size = sizeof(EVENT_TRACE_PROPERTIES) + sizeof(kSessionName);
  properties_.assign(size, 0);
  auto* properties = reinterpret_cast<EVENT_TRACE_PROPERTIES*>(properties_.data());
  properties->Wnode.BufferSize = static_cast<ULONG>(size);
  properties->Wnode.Flags = WNODE_FLAG_TRACED_GUID;
  properties->Wnode.ClientContext = 1;  // QueryPerformanceCounter
  properties->LogFileMode =
      EVENT_TRACE_REAL_TIME_MODE | (fast ? EVENT_TRACE_USE_MS_FLUSH_TIMER : 0);
  properties->FlushTimer = fast ? kFlushMs : 1;  // milliseconds, or seconds
  properties->BufferSize = 16;
  properties->MinimumBuffers = 4;
  properties->MaximumBuffers = 16;
  properties->LoggerNameOffset = sizeof(EVENT_TRACE_PROPERTIES);
  std::memcpy(properties_.data() + sizeof(EVENT_TRACE_PROPERTIES), kSessionName,
              sizeof(kSessionName));
  return properties;
}

bool EtwProcessStarts::Start(std::string* error) {
  // A session left behind by a run that was killed keeps the name.
  ControlTraceW(0, kSessionName, Properties(), EVENT_TRACE_CONTROL_STOP);
  ULONG status = StartTraceW(&session_, kSessionName, Properties());
  if (status == ERROR_INVALID_PARAMETER) {
    // No millisecond timer here: events still come, up to a second late,
    // and the scan keeps the 150 ms bound.
    status = StartTraceW(&session_, kSessionName, Properties(false));
  }
  if (status != ERROR_SUCCESS) {
    *error = "StartTrace failed (error " + std::to_string(status) + ")";
    session_ = 0;
    return false;
  }
  status = EnableTraceEx2(session_, &kKernelProcess, EVENT_CONTROL_CODE_ENABLE_PROVIDER,
                          TRACE_LEVEL_INFORMATION, kProcessKeyword, 0, 0, nullptr);
  if (status != ERROR_SUCCESS) {
    *error = "EnableTraceEx2 failed (error " + std::to_string(status) + ")";
    Stop();
    return false;
  }
  EVENT_TRACE_LOGFILEW log{};
  log.LoggerName = const_cast<LPWSTR>(kSessionName);
  log.ProcessTraceMode = PROCESS_TRACE_MODE_REAL_TIME | PROCESS_TRACE_MODE_EVENT_RECORD;
  log.EventRecordCallback = &EtwProcessStarts::OnEvent;
  log.Context = this;
  trace_ = OpenTraceW(&log);
  if (trace_ == INVALID_PROCESSTRACE_HANDLE) {
    *error = "OpenTrace failed (error " + std::to_string(GetLastError()) + ")";
    Stop();
    return false;
  }
  thread_ = std::thread([this] {
    TRACEHANDLE handle = trace_;
    ProcessTrace(&handle, 1, nullptr, nullptr);
  });
  return true;
}

void EtwProcessStarts::Stop() {
  if (session_ != 0) {
    ControlTraceW(session_, nullptr, Properties(), EVENT_TRACE_CONTROL_STOP);
    session_ = 0;
  }
  if (trace_ != INVALID_PROCESSTRACE_HANDLE) {
    CloseTrace(trace_);
    trace_ = INVALID_PROCESSTRACE_HANDLE;
  }
  if (thread_.joinable()) thread_.join();
}

void WINAPI EtwProcessStarts::OnEvent(PEVENT_RECORD record) {
  if (!record || record->EventHeader.EventDescriptor.Id != kProcessStart ||
      !IsEqualGUID(record->EventHeader.ProviderId, kKernelProcess)) {
    return;
  }
  auto* self = static_cast<EtwProcessStarts*>(record->UserContext);
  if (self && self->on_start_) self->on_start_();
}

}  // namespace amc_guard_service
