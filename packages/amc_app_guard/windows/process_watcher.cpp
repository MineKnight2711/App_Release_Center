#include "process_watcher.h"

#include <winternl.h>

#include <algorithm>
#include <cwctype>

namespace amc_guard {
namespace {

constexpr DWORD kIntervalMs = 150;
constexpr ULONG kSystemProcessInformation = 5;
constexpr LONG kInfoLengthMismatch = static_cast<LONG>(0xC0000004L);
constexpr int kMaxAncestors = 64;

// SYSTEM_PROCESS_INFORMATION and SYSTEM_THREAD_INFORMATION as the kernel
// writes them. winternl.h hides the fields this needs (creation time, parent,
// thread state) behind Reserved arrays.
struct SysThread {
  LARGE_INTEGER kernel_time;
  LARGE_INTEGER user_time;
  LARGE_INTEGER create_time;
  ULONG wait_time;
  PVOID start_address;
  HANDLE unique_process;
  HANDLE unique_thread;
  LONG priority;
  LONG base_priority;
  ULONG context_switches;
  ULONG thread_state;
  ULONG wait_reason;
};

struct SysProcess {
  ULONG next_entry_offset;
  ULONG number_of_threads;
  LARGE_INTEGER working_set_private_size;
  ULONG hard_fault_count;
  ULONG number_of_threads_high_watermark;
  ULONGLONG cycle_time;
  LARGE_INTEGER create_time;
  LARGE_INTEGER user_time;
  LARGE_INTEGER kernel_time;
  UNICODE_STRING image_name;
  LONG base_priority;
  HANDLE unique_process_id;
  HANDLE inherited_from_unique_process_id;
  ULONG handle_count;
  ULONG session_id;
  ULONG_PTR unique_process_key;
  SIZE_T peak_virtual_size;
  SIZE_T virtual_size;
  ULONG page_fault_count;
  SIZE_T peak_working_set_size;
  SIZE_T working_set_size;
  SIZE_T quota_peak_paged_pool_usage;
  SIZE_T quota_paged_pool_usage;
  SIZE_T quota_peak_non_paged_pool_usage;
  SIZE_T quota_non_paged_pool_usage;
  SIZE_T pagefile_usage;
  SIZE_T peak_pagefile_usage;
  SIZE_T private_page_count;
  LARGE_INTEGER read_operation_count;
  LARGE_INTEGER write_operation_count;
  LARGE_INTEGER other_operation_count;
  LARGE_INTEGER read_transfer_count;
  LARGE_INTEGER write_transfer_count;
  LARGE_INTEGER other_transfer_count;
};

#if defined(_WIN64)
static_assert(sizeof(SysProcess) == 0x100, "SYSTEM_PROCESS_INFORMATION layout");
static_assert(sizeof(SysThread) == 0x50, "SYSTEM_THREAD_INFORMATION layout");
#endif

// KTHREAD_STATE Waiting and KWAIT_REASON Suspended.
constexpr ULONG kThreadWaiting = 5;
constexpr ULONG kWaitSuspended = 5;

using NtQuerySystemInformationFn = LONG(NTAPI*)(ULONG, PVOID, ULONG, PULONG);
using NtProcessFn = LONG(NTAPI*)(HANDLE);

struct Ntdll {
  NtQuerySystemInformationFn query = nullptr;
  NtProcessFn suspend = nullptr;
  NtProcessFn resume = nullptr;
  Ntdll() {
    HMODULE module = GetModuleHandleW(L"ntdll.dll");
    if (!module) return;
    query = reinterpret_cast<NtQuerySystemInformationFn>(
        GetProcAddress(module, "NtQuerySystemInformation"));
    suspend = reinterpret_cast<NtProcessFn>(GetProcAddress(module, "NtSuspendProcess"));
    resume = reinterpret_cast<NtProcessFn>(GetProcAddress(module, "NtResumeProcess"));
  }
};

const Ntdll& Nt() {
  static const Ntdll ntdll;
  return ntdll;
}

ProcessWatcher* g_watcher = nullptr;

void CALLBACK WinEventProc(HWINEVENTHOOK, DWORD, HWND window, LONG object, LONG child,
                           DWORD, DWORD) {
  if (object != OBJID_WINDOW || child != CHILDID_SELF || !window) return;
  if (ProcessWatcher* watcher = g_watcher) watcher->OnWindowCreated(window);
}

ULONGLONG FileTimeTicks(const FILETIME& time) {
  return (static_cast<ULONGLONG>(time.dwHighDateTime) << 32) | time.dwLowDateTime;
}

ULONGLONG CreationTime(HANDLE process) {
  FILETIME created{}, exited{}, kernel{}, user{};
  if (!GetProcessTimes(process, &created, &exited, &kernel, &user)) return 0;
  return FileTimeTicks(created);
}

std::wstring FileName(const std::wstring& path) {
  const size_t slash = path.find_last_of(L"\\/");
  return slash == std::wstring::npos ? path : path.substr(slash + 1);
}

}  // namespace

std::wstring Lower(std::wstring value) {
  std::transform(value.begin(), value.end(), value.begin(),
                 [](wchar_t c) { return static_cast<wchar_t>(std::towlower(c)); });
  return value;
}

std::wstring Utf8ToWide(const std::string& value) {
  if (value.empty()) return {};
  const int length = MultiByteToWideChar(CP_UTF8, 0, value.data(),
                                         static_cast<int>(value.size()), nullptr, 0);
  std::wstring out(length, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, value.data(), static_cast<int>(value.size()), out.data(),
                      length);
  return out;
}

std::string WideToUtf8(const std::wstring& value) {
  if (value.empty()) return {};
  const int length = WideCharToMultiByte(CP_UTF8, 0, value.data(),
                                         static_cast<int>(value.size()), nullptr, 0, nullptr,
                                         nullptr);
  std::string out(length, '\0');
  WideCharToMultiByte(CP_UTF8, 0, value.data(), static_cast<int>(value.size()), out.data(),
                      length, nullptr, nullptr);
  return out;
}

std::wstring ProcessPath(HANDLE process) {
  wchar_t path[32768];
  DWORD size = static_cast<DWORD>(std::size(path));
  if (!QueryFullProcessImageNameW(process, 0, path, &size)) return {};
  return std::wstring(path, size);
}

bool IsProtectedSystemName(const std::wstring& name) {
  // Freezing any of these freezes the desktop, the sign-in screen or the
  // prompt that is supposed to unlock things.
  static const std::set<std::wstring> kProtected = {
      L"explorer.exe",       L"dwm.exe",
      L"csrss.exe",          L"winlogon.exe",
      L"svchost.exe",        L"lsass.exe",
      L"services.exe",       L"smss.exe",
      L"wininit.exe",        L"logonui.exe",
      L"sihost.exe",         L"conhost.exe",
      L"taskhostw.exe",      L"runtimebroker.exe",
      L"startmenuexperiencehost.exe", L"shellexperiencehost.exe",
      L"searchhost.exe",     L"textinputhost.exe",
      L"ctfmon.exe",         L"fontdrvhost.exe",
      L"dllhost.exe",        L"applicationframehost.exe",
      L"consent.exe",        L"audiodg.exe",
      L"securityhealthsystray.exe", L"lockapp.exe",
      L"userinit.exe",       L"werfault.exe",
  };
  return kProtected.count(name) > 0;
}

bool ReadVersionStrings(const std::wstring& path, std::wstring* original,
                        std::wstring* product, std::wstring* description) {
  DWORD ignored = 0;
  const DWORD size = GetFileVersionInfoSizeW(path.c_str(), &ignored);
  if (size == 0) return false;
  std::vector<BYTE> data(size);
  if (!GetFileVersionInfoW(path.c_str(), 0, size, data.data())) return false;
  struct Translation {
    WORD language;
    WORD code_page;
  };
  Translation* translations = nullptr;
  UINT length = 0;
  std::vector<Translation> candidates;
  if (VerQueryValueW(data.data(), L"\\VarFileInfo\\Translation",
                     reinterpret_cast<void**>(&translations), &length) &&
      translations) {
    for (UINT i = 0; i < length / sizeof(Translation); ++i) candidates.push_back(translations[i]);
  }
  // en-US Unicode and language-neutral Unicode cover files without a table.
  candidates.push_back({0x0409, 0x04B0});
  candidates.push_back({0x0000, 0x04B0});
  auto read = [&](const wchar_t* key, std::wstring* out) {
    if (!out) return;
    for (const auto& t : candidates) {
      wchar_t query[128];
      swprintf_s(query, L"\\StringFileInfo\\%04x%04x\\%s", t.language, t.code_page, key);
      wchar_t* value = nullptr;
      UINT value_length = 0;
      if (VerQueryValueW(data.data(), query, reinterpret_cast<void**>(&value), &value_length) &&
          value && value_length > 1) {
        *out = std::wstring(value, wcsnlen(value, value_length));
        return;
      }
    }
  };
  read(L"OriginalFilename", original);
  read(L"ProductName", product);
  read(L"FileDescription", description);
  return true;
}

ProcessWatcher::ProcessWatcher(Sink sink, WatcherOptions options)
    : sink_(std::move(sink)), options_(options) {
  self_pid_ = GetCurrentProcessId();
  self_created_ = CreationTime(GetCurrentProcess());
  ProcessIdToSessionId(self_pid_, &session_);
  self_name_ = Lower(FileName(ProcessPath(GetCurrentProcess())));
  wake_ = CreateEventW(nullptr, FALSE, FALSE, nullptr);
}

ProcessWatcher::~ProcessWatcher() {
  Stop();
  {
    std::lock_guard<std::mutex> lock(mutex_);
    // Nobody answered for these. Ending them is the safe way out; resuming
    // would hand the app over because AMC went away.
    KillAll();
  }
  if (wake_) CloseHandle(wake_);
}

void ProcessWatcher::Start() {
  if (running_) return;
  stop_ = false;
  g_watcher = this;
  worker_ = std::thread([this] { Loop(); });
  if (options_.window_hook) hook_ = std::thread([this] { HookLoop(); });
  running_ = true;
}

void ProcessWatcher::Stop() {
  if (!running_) return;
  stop_ = true;
  if (wake_) SetEvent(wake_);
  for (int i = 0; i < 100 && hook_.joinable() && hook_thread_id_ == 0; ++i) Sleep(5);
  if (const DWORD id = hook_thread_id_) PostThreadMessageW(id, WM_QUIT, 0, 0);
  if (worker_.joinable()) worker_.join();
  if (hook_.joinable()) hook_.join();
  hook_thread_id_ = 0;
  g_watcher = nullptr;
  running_ = false;
}

void ProcessWatcher::HookLoop() {
  MSG message;
  PeekMessageW(&message, nullptr, WM_USER, WM_USER, PM_NOREMOVE);
  hook_thread_id_ = GetCurrentThreadId();
  HWINEVENTHOOK hook =
      SetWinEventHook(EVENT_OBJECT_CREATE, EVENT_OBJECT_SHOW, nullptr, WinEventProc, 0, 0,
                      WINEVENT_OUTOFCONTEXT | WINEVENT_SKIPOWNPROCESS);
  while (!stop_ && GetMessageW(&message, nullptr, 0, 0) > 0) {
    TranslateMessage(&message);
    DispatchMessageW(&message);
  }
  if (hook) UnhookWinEvent(hook);
}

void ProcessWatcher::OnWindowCreated(HWND window) {
  if (GetAncestor(window, GA_PARENT) != GetDesktopWindow()) return;
  DWORD pid = 0;
  GetWindowThreadProcessId(window, &pid);
  if (pid == 0) return;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    if (tracked_.count(pid)) return;
  }
  SetEvent(wake_);
}

void ProcessWatcher::Loop() {
  while (!stop_) {
    WaitForSingleObject(wake_, kIntervalMs);
    if (stop_) break;
    std::vector<Event> events;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      if (enabled_ && !rules_.empty()) Scan(&events);
    }
    for (auto& event : events) sink_(std::move(event));
  }
}

bool ProcessWatcher::Query(std::vector<BYTE>* buffer) {
  if (!Nt().query) return false;
  if (buffer->empty()) buffer->resize(1 << 20);
  for (int attempt = 0; attempt < 5; ++attempt) {
    ULONG needed = 0;
    const LONG status = Nt().query(kSystemProcessInformation, buffer->data(),
                                   static_cast<ULONG>(buffer->size()), &needed);
    if (status >= 0) return true;
    if (status != kInfoLengthMismatch) return false;
    buffer->resize(std::max<size_t>(static_cast<size_t>(needed) + (256 << 10), buffer->size() * 2));
  }
  return false;
}

void ProcessWatcher::Parse(const std::vector<BYTE>& buffer, std::vector<Entry>* entries) {
  size_t offset = 0;
  while (offset + sizeof(SysProcess) <= buffer.size()) {
    const auto* process = reinterpret_cast<const SysProcess*>(buffer.data() + offset);
    Entry entry;
    entry.pid = static_cast<DWORD>(reinterpret_cast<ULONG_PTR>(process->unique_process_id));
    entry.parent =
        static_cast<DWORD>(reinterpret_cast<ULONG_PTR>(process->inherited_from_unique_process_id));
    entry.created = static_cast<ULONGLONG>(process->create_time.QuadPart);
    entry.session = process->session_id;
    entry.offset = offset;
    if (process->image_name.Buffer && process->image_name.Length > 0) {
      entry.name = Lower(std::wstring(process->image_name.Buffer,
                                      process->image_name.Length / sizeof(wchar_t)));
    }
    if (entry.pid != 0) entries->push_back(std::move(entry));
    if (process->next_entry_offset == 0) break;
    offset += process->next_entry_offset;
  }
}

bool ProcessWatcher::AllSuspended(const std::vector<BYTE>& buffer, DWORD pid) const {
  size_t offset = 0;
  while (offset + sizeof(SysProcess) <= buffer.size()) {
    const auto* process = reinterpret_cast<const SysProcess*>(buffer.data() + offset);
    if (static_cast<DWORD>(reinterpret_cast<ULONG_PTR>(process->unique_process_id)) == pid) {
      const auto* threads = reinterpret_cast<const SysThread*>(process + 1);
      if (process->number_of_threads == 0) return false;
      for (ULONG i = 0; i < process->number_of_threads; ++i) {
        if (threads[i].thread_state != kThreadWaiting || threads[i].wait_reason != kWaitSuspended)
          return false;
      }
      return true;
    }
    if (process->next_entry_offset == 0) break;
    offset += process->next_entry_offset;
  }
  return false;
}

void ProcessWatcher::Scan(std::vector<Event>* events) {
  if (!Query(&buffer_)) return;
  std::vector<Entry> entries;
  Parse(buffer_, &entries);
  std::unordered_map<DWORD, size_t> index;
  index.reserve(entries.size());
  for (size_t i = 0; i < entries.size(); ++i) index[entries[i].pid] = i;

  // Gone, or the PID now belongs to someone else.
  for (auto it = tracked_.begin(); it != tracked_.end();) {
    const auto found = index.find(it->first);
    if (found != index.end() && entries[found->second].created == it->second.created) {
      ++it;
      continue;
    }
    if (it->second.state == State::kHeld) {
      auto hold = holds_.find(it->second.hold);
      if (hold != holds_.end()) {
        auto& processes = hold->second.processes;
        for (auto p = processes.begin(); p != processes.end();) {
          if (p->key.pid == it->first) {
            CloseHandle(p->handle);
            p = processes.erase(p);
          } else {
            ++p;
          }
        }
      }
    }
    it = tracked_.erase(it);
  }

  // New processes, parents before children so a child can join its parent's
  // hold or inherit its unlock.
  std::vector<size_t> fresh;
  for (size_t i = 0; i < entries.size(); ++i) {
    if (!tracked_.count(entries[i].pid)) fresh.push_back(i);
  }
  std::sort(fresh.begin(), fresh.end(),
            [&](size_t a, size_t b) { return entries[a].created < entries[b].created; });
  for (const size_t i : fresh) Classify(entries[i], index, entries, events);

  for (auto it = holds_.begin(); it != holds_.end();) {
    if (!it->second.processes.empty()) {
      ++it;
      continue;
    }
    Event event;
    event.kind = Event::Kind::kHoldEnded;
    event.hold_id = it->first;
    event.rule_id = it->second.rule;
    event.reason = "exited";
    events->push_back(std::move(event));
    it = holds_.erase(it);
  }

  std::set<std::string> alive;
  for (const auto& [pid, tracked] : tracked_) {
    if (tracked.state == State::kAllowed) alive.insert(tracked.rule);
  }
  for (auto it = unlocked_.begin(); it != unlocked_.end();) {
    if (alive.count(*it)) {
      ++it;
      continue;
    }
    Event event;
    event.kind = Event::Kind::kRelocked;
    event.rule_id = *it;
    events->push_back(std::move(event));
    it = unlocked_.erase(it);
  }
}

bool ProcessWatcher::InScope(DWORD session) const {
  return options_.all_user_sessions ? session != 0 : session == session_;
}

bool ProcessWatcher::IsLiveRoot(DWORD pid, ULONGLONG child_created,
                                const std::unordered_map<DWORD, size_t>& index,
                                const std::vector<Entry>& entries) const {
  if (pid == self_pid_) return self_created_ <= child_created;
  const auto root = exempt_roots_.find(pid);
  if (root == exempt_roots_.end() || root->second > child_created) return false;
  // A dead root's PID may belong to someone else by now.
  const auto alive = index.find(pid);
  return alive != index.end() && entries[alive->second].created == root->second;
}

bool ProcessWatcher::IsOwnDescendant(const Entry& entry,
                                     const std::unordered_map<DWORD, size_t>& index,
                                     const std::vector<Entry>& entries) const {
  const Entry* current = &entry;
  for (int depth = 0; depth < kMaxAncestors; ++depth) {
    if (current->parent == self_pid_ || exempt_roots_.count(current->parent)) {
      return IsLiveRoot(current->parent, current->created, index, entries);
    }
    const auto parent = index.find(current->parent);
    if (parent == index.end()) return false;
    const Entry& next = entries[parent->second];
    // A parent created after its child is a reused PID, not the parent.
    if (next.created > current->created || next.pid == current->pid) return false;
    current = &next;
  }
  return false;
}

int64_t ProcessWatcher::HeldAncestor(const Entry& entry,
                                     const std::unordered_map<DWORD, size_t>& index,
                                     const std::vector<Entry>& entries) const {
  const Entry* current = &entry;
  for (int depth = 0; depth < kMaxAncestors; ++depth) {
    const auto parent = index.find(current->parent);
    if (parent == index.end()) return 0;
    const Entry& next = entries[parent->second];
    if (next.created > current->created || next.pid == current->pid) return 0;
    const auto tracked = tracked_.find(next.pid);
    if (tracked != tracked_.end() && tracked->second.created == next.created &&
        tracked->second.state == State::kHeld) {
      return tracked->second.hold;
    }
    current = &next;
  }
  return 0;
}

ProcessWatcher::VersionInfo ProcessWatcher::VersionFor(DWORD pid, std::wstring* path) {
  HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!process) return {};
  *path = ProcessPath(process);
  CloseHandle(process);
  if (path->empty()) return {};
  const std::wstring key = Lower(*path);
  const auto cached = versions_.find(key);
  if (cached != versions_.end()) return cached->second;
  VersionInfo info;
  ReadVersionStrings(*path, &info.original, &info.product, nullptr);
  info.original = Lower(info.original);
  info.product = Lower(info.product);
  if (versions_.size() > 4096) versions_.clear();
  versions_[key] = info;
  return info;
}

const Rule* ProcessWatcher::Match(const Entry& entry) {
  if (entry.name.empty() || IsProtectedSystemName(entry.name) || entry.name == self_name_)
    return nullptr;
  for (const auto& rule : rules_) {
    if (!rule.exe.empty() && rule.exe == entry.name) return &rule;
  }
  bool by_version = false;
  for (const auto& rule : rules_) by_version = by_version || !rule.original.empty();
  if (!by_version) return nullptr;
  std::wstring path;
  const VersionInfo info = VersionFor(entry.pid, &path);
  if (info.original.empty()) return nullptr;
  for (const auto& rule : rules_) {
    if (!rule.original.empty() && rule.original == info.original &&
        rule.product == info.product) {
      return &rule;
    }
  }
  return nullptr;
}

HANDLE ProcessWatcher::Suspend(const Entry& entry) {
  return SuspendProcess(entry.pid, entry.created);
}

HANDLE ProcessWatcher::SuspendProcess(DWORD pid, ULONGLONG created) {
  if (!Nt().suspend) return nullptr;
  HANDLE process = OpenProcess(PROCESS_SUSPEND_RESUME | PROCESS_TERMINATE |
                                   PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE,
                               FALSE, pid);
  if (!process) return nullptr;
  if (CreationTime(process) != created || Nt().suspend(process) < 0) {
    CloseHandle(process);
    return nullptr;
  }
  return process;
}

void ProcessWatcher::Classify(const Entry& entry, const std::unordered_map<DWORD, size_t>& index,
                              const std::vector<Entry>& entries, std::vector<Event>* events) {
  Tracked tracked;
  tracked.created = entry.created;
  tracked.parent = entry.parent;
  tracked.session = entry.session;
  auto remember = [&] { tracked_[entry.pid] = tracked; };

  const auto root = exempt_roots_.find(entry.pid);
  const bool exempt_root = root != exempt_roots_.end() && root->second == entry.created;
  if (!InScope(entry.session) || entry.pid == self_pid_ || exempt_root ||
      (ignore_own_tree_ && IsOwnDescendant(entry, index, entries))) {
    remember();
    return;
  }
  const bool system = IsProtectedSystemName(entry.name);
  const int64_t parent_hold = system ? 0 : HeldAncestor(entry, index, entries);
  const Rule* rule = Match(entry);
  if (!rule && parent_hold == 0) {
    remember();
    return;
  }
  if (rule && parent_hold == 0) {
    if (trust_processes_.count(ProcessKey{entry.pid, entry.created})) unlocked_.insert(rule->id);
    if (unlocked_.count(rule->id)) {
      tracked.state = State::kAllowed;
      tracked.rule = rule->id;
      remember();
      return;
    }
  }

  const std::string rule_id = parent_hold ? holds_[parent_hold].rule : rule->id;
  int64_t hold_id = parent_hold;
  if (hold_id == 0) {
    for (const auto& [id, hold] : holds_) {
      if (hold.rule == rule_id) {
        hold_id = id;
        break;
      }
    }
  }

  HANDLE handle = Suspend(entry);
  if (!handle) {
    const DWORD error = GetLastError();
    tracked.state = State::kUnprotected;
    tracked.rule = rule_id;
    remember();
    if (rule) {
      Event event;
      event.kind = Event::Kind::kUnprotected;
      event.rule_id = rule_id;
      event.pid = entry.pid;
      event.session = entry.session;
      event.name = entry.name;
      std::wstring path;
      VersionFor(entry.pid, &path);
      event.path = path;
      event.reason = error == ERROR_ACCESS_DENIED ? "access_denied" : "suspend_failed";
      events->push_back(std::move(event));
    }
    return;
  }

  const bool fresh_hold = hold_id == 0;
  if (fresh_hold) {
    hold_id = next_hold_++;
    Hold hold;
    hold.id = hold_id;
    hold.rule = rule_id;
    hold.name = entry.name;
    hold.path = ProcessPath(handle);
    holds_[hold_id] = std::move(hold);
  }
  holds_[hold_id].processes.push_back(HeldProcess{ProcessKey{entry.pid, entry.created}, handle});
  tracked.state = State::kHeld;
  tracked.rule = rule_id;
  tracked.hold = hold_id;
  remember();

  if (fresh_hold) {
    Event event;
    event.kind = Event::Kind::kHeld;
    event.hold_id = hold_id;
    event.rule_id = rule_id;
    event.pid = entry.pid;
    event.session = entry.session;
    event.name = holds_[hold_id].name;
    event.path = holds_[hold_id].path;
    events->push_back(std::move(event));
  }
}

void ProcessWatcher::Configure(bool enabled, std::vector<Rule> rules,
                               std::set<std::string> trust_rules,
                               std::set<ProcessKey> trust_processes, bool ignore_own_tree) {
  const bool active = enabled && !rules.empty();
  {
    std::lock_guard<std::mutex> lock(mutex_);
    std::set<std::string> ids;
    for (const auto& rule : rules) ids.insert(rule.id);

    // A hold for a rule that no longer exists has nothing left to guard.
    for (auto it = holds_.begin(); it != holds_.end();) {
      if (active && ids.count(it->second.rule)) {
        ++it;
        continue;
      }
      for (auto& process : it->second.processes) {
        if (Nt().resume) Nt().resume(process.handle);
        CloseHandle(process.handle);
      }
      it = holds_.erase(it);
    }
    for (auto it = unlocked_.begin(); it != unlocked_.end();) {
      it = ids.count(*it) ? std::next(it) : unlocked_.erase(it);
    }
    for (const auto& id : trust_rules) {
      if (ids.count(id)) unlocked_.insert(id);
    }
    // Everything not held, or allowed under a rule that still exists, is
    // looked at again under the new rules.
    for (auto it = tracked_.begin(); it != tracked_.end();) {
      const auto& tracked = it->second;
      const bool keep = (tracked.state == State::kHeld && holds_.count(tracked.hold)) ||
                        (tracked.state == State::kAllowed && ids.count(tracked.rule));
      it = keep ? std::next(it) : tracked_.erase(it);
    }
    rules_ = std::move(rules);
    trust_processes_ = std::move(trust_processes);
    enabled_ = enabled;
    ignore_own_tree_ = ignore_own_tree;
    if (!active) {
      tracked_.clear();
      unlocked_.clear();
    }
  }
  if (active) {
    Start();
    SetEvent(wake_);
  } else {
    Stop();
  }
}

bool ProcessWatcher::Release(int64_t hold_id) {
  std::lock_guard<std::mutex> lock(mutex_);
  const auto hold = holds_.find(hold_id);
  if (hold == holds_.end()) return false;
  for (auto& process : hold->second.processes) {
    if (Nt().resume) Nt().resume(process.handle);
    CloseHandle(process.handle);
    auto tracked = tracked_.find(process.key.pid);
    if (tracked != tracked_.end()) {
      tracked->second.state = State::kAllowed;
      tracked->second.hold = 0;
    }
  }
  unlocked_.insert(hold->second.rule);
  holds_.erase(hold);
  return true;
}

int ProcessWatcher::Relock(const std::set<std::string>& rules, DWORD session) {
  std::vector<Event> events;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    std::map<std::string, int64_t> fresh;
    for (auto& [pid, tracked] : tracked_) {
      if (tracked.state != State::kAllowed) continue;
      if (!rules.empty() && !rules.count(tracked.rule)) continue;
      if (session != kAnySession && tracked.session != session) continue;
      HANDLE handle = SuspendProcess(pid, tracked.created);
      if (!handle) continue;
      auto found = fresh.find(tracked.rule);
      int64_t hold_id = 0;
      if (found == fresh.end()) {
        hold_id = next_hold_++;
        Hold hold;
        hold.id = hold_id;
        hold.rule = tracked.rule;
        hold.path = ProcessPath(handle);
        hold.name = Lower(FileName(hold.path));
        Event event;
        event.kind = Event::Kind::kHeld;
        event.hold_id = hold_id;
        event.rule_id = tracked.rule;
        event.pid = pid;
        event.session = tracked.session;
        event.name = hold.name;
        event.path = hold.path;
        event.relock = true;
        events.push_back(std::move(event));
        holds_[hold_id] = std::move(hold);
        fresh[tracked.rule] = hold_id;
      } else {
        hold_id = found->second;
      }
      holds_[hold_id].processes.push_back(HeldProcess{ProcessKey{pid, tracked.created}, handle});
      tracked.state = State::kHeld;
      tracked.hold = hold_id;
    }
    // Locked again: the next launch joins the new hold instead of walking in,
    // unless a session-limited relock left the rule open in another session.
    for (const auto& [rule, id] : fresh) {
      bool still_open = false;
      for (const auto& [other_pid, other] : tracked_) {
        still_open = still_open || (session != kAnySession && other.session != session &&
                                    other.state == State::kAllowed && other.rule == rule);
      }
      if (!still_open) unlocked_.erase(rule);
    }
  }
  const int count = static_cast<int>(events.size());
  for (auto& event : events) sink_(std::move(event));
  return count;
}

bool ProcessWatcher::Kill(int64_t hold_id) {
  std::lock_guard<std::mutex> lock(mutex_);
  const auto hold = holds_.find(hold_id);
  if (hold == holds_.end()) return false;
  for (auto& process : hold->second.processes) {
    TerminateProcess(process.handle, 1);
    CloseHandle(process.handle);
    auto tracked = tracked_.find(process.key.pid);
    if (tracked != tracked_.end()) {
      tracked->second.state = State::kIgnored;
      tracked->second.hold = 0;
    }
  }
  holds_.erase(hold);
  return true;
}

void ProcessWatcher::KillAll() {
  for (auto& [id, hold] : holds_) {
    for (auto& process : hold.processes) {
      TerminateProcess(process.handle, 1);
      CloseHandle(process.handle);
    }
  }
  holds_.clear();
}

void ProcessWatcher::SetExemptRoots(std::vector<ProcessKey> roots) {
  {
    std::lock_guard<std::mutex> lock(mutex_);
    // Only processes that start from now on are sorted under the new roots;
    // nothing already running changes state.
    exempt_roots_.clear();
    for (const auto& root : roots) exempt_roots_[root.pid] = root.created;
  }
  Wake();
}

void ProcessWatcher::Wake() {
  if (wake_) SetEvent(wake_);
}

Status ProcessWatcher::Snapshot() {
  std::lock_guard<std::mutex> lock(mutex_);
  Status status;
  status.running = running_;
  std::vector<BYTE> buffer;
  const bool fresh = Query(&buffer);
  for (const auto& [id, hold] : holds_) {
    HoldStatus entry;
    entry.id = id;
    entry.rule_id = hold.rule;
    entry.suspended = fresh && !hold.processes.empty();
    for (const auto& process : hold.processes) {
      entry.pids.push_back(process.key.pid);
      entry.keys.push_back(process.key);
      if (fresh && !AllSuspended(buffer, process.key.pid)) entry.suspended = false;
    }
    status.holds.push_back(std::move(entry));
  }
  status.unlocked.assign(unlocked_.begin(), unlocked_.end());
  for (const auto& [pid, tracked] : tracked_) {
    if (tracked.state == State::kAllowed) {
      status.allowed.push_back(AllowedStatus{ProcessKey{pid, tracked.created}, tracked.rule});
    }
  }
  return status;
}

}  // namespace amc_guard
