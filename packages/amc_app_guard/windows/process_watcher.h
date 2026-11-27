#ifndef AMC_APP_GUARD_PROCESS_WATCHER_H_
#define AMC_APP_GUARD_PROCESS_WATCHER_H_

#include <windows.h>

#include <atomic>
#include <cstdint>
#include <functional>
#include <map>
#include <mutex>
#include <set>
#include <string>
#include <thread>
#include <unordered_map>
#include <utility>
#include <vector>

namespace amc_guard {

// One locked app. Every string is lower case.
struct Rule {
  std::string id;
  std::wstring exe;
  std::wstring original;
  std::wstring product;
};

// A PID alone is not an identity on Windows: PIDs are reused within seconds.
// The creation time (FILETIME ticks) makes it one.
struct ProcessKey {
  DWORD pid = 0;
  ULONGLONG created = 0;
  bool operator<(const ProcessKey& other) const {
    return pid != other.pid ? pid < other.pid : created < other.created;
  }
};

struct Event {
  enum class Kind { kHeld, kHoldEnded, kRelocked, kUnprotected };
  Kind kind = Kind::kHeld;
  int64_t hold_id = 0;
  std::string rule_id;
  DWORD pid = 0;
  std::wstring name;
  std::wstring path;
  std::string reason;
  bool relock = false;
};

struct HoldStatus {
  int64_t id = 0;
  std::string rule_id;
  std::vector<DWORD> pids;
  bool suspended = false;
};

struct AllowedStatus {
  ProcessKey key;
  std::string rule_id;
};

struct Status {
  bool running = false;
  std::vector<HoldStatus> holds;
  std::vector<std::string> unlocked;
  std::vector<AllowedStatus> allowed;
};

// Watches process starts in this session and freezes the ones a rule names.
//
// A scan runs every kIntervalMs, and at once whenever a top-level window
// appears for a process the watcher has not seen yet, so most apps are frozen
// before their first window is drawn.
//
// An app stays unlocked, once released, until its last process exits: a
// second launch of an app that is already open is let through, and the next
// launch after it closes asks again.
class ProcessWatcher {
 public:
  using Sink = std::function<void(Event)>;

  explicit ProcessWatcher(Sink sink);
  ~ProcessWatcher();

  ProcessWatcher(const ProcessWatcher&) = delete;
  ProcessWatcher& operator=(const ProcessWatcher&) = delete;

  void Configure(bool enabled, std::vector<Rule> rules,
                 std::set<std::string> trust_rules,
                 std::set<ProcessKey> trust_processes, bool ignore_own_tree);
  bool Release(int64_t hold_id);
  bool Kill(int64_t hold_id);
  // Freezes the running processes of unlocked rules (all when empty) and
  // reports one hold per rule. Returns the number of holds.
  int Relock(const std::set<std::string>& rules);
  Status Snapshot();

  // Called from the WinEvent hook thread.
  void OnWindowCreated(HWND window);

 private:
  enum class State { kIgnored, kAllowed, kHeld, kUnprotected };

  struct Tracked {
    ULONGLONG created = 0;
    DWORD parent = 0;
    State state = State::kIgnored;
    std::string rule;
    int64_t hold = 0;
  };

  struct HeldProcess {
    ProcessKey key;
    HANDLE handle = nullptr;
  };

  struct Hold {
    int64_t id = 0;
    std::string rule;
    std::wstring name;
    std::wstring path;
    std::vector<HeldProcess> processes;
  };

  struct Entry {
    DWORD pid = 0;
    DWORD parent = 0;
    ULONGLONG created = 0;
    DWORD session = 0;
    std::wstring name;
    size_t offset = 0;
  };

  struct VersionInfo {
    std::wstring original;
    std::wstring product;
  };

  void Start();
  void Stop();
  void Loop();
  void HookLoop();
  bool Query(std::vector<BYTE>* buffer);
  void Parse(const std::vector<BYTE>& buffer, std::vector<Entry>* entries);
  void Scan(std::vector<Event>* events);
  void Classify(const Entry& entry, const std::unordered_map<DWORD, size_t>& index,
                const std::vector<Entry>& entries, std::vector<Event>* events);
  const Rule* Match(const Entry& entry);
  bool IsOwnDescendant(const Entry& entry, const std::unordered_map<DWORD, size_t>& index,
                       const std::vector<Entry>& entries) const;
  int64_t HeldAncestor(const Entry& entry, const std::unordered_map<DWORD, size_t>& index,
                       const std::vector<Entry>& entries) const;
  HANDLE Suspend(const Entry& entry);
  HANDLE SuspendProcess(DWORD pid, ULONGLONG created);
  VersionInfo VersionFor(DWORD pid, std::wstring* path);
  void ResumeAll();
  void KillAll();
  bool AllSuspended(const std::vector<BYTE>& buffer, DWORD pid) const;

  Sink sink_;
  std::mutex mutex_;
  std::vector<Rule> rules_;
  bool enabled_ = false;
  bool ignore_own_tree_ = true;
  std::set<ProcessKey> trust_processes_;
  std::unordered_map<DWORD, Tracked> tracked_;
  std::map<int64_t, Hold> holds_;
  std::set<std::string> unlocked_;
  std::map<std::wstring, VersionInfo> versions_;
  std::vector<BYTE> buffer_;
  int64_t next_hold_ = 1;

  DWORD self_pid_ = 0;
  ULONGLONG self_created_ = 0;
  DWORD session_ = 0;
  std::wstring self_name_;

  std::atomic<bool> stop_{false};
  HANDLE wake_ = nullptr;
  std::thread worker_;
  std::thread hook_;
  std::atomic<DWORD> hook_thread_id_{0};
  bool running_ = false;
};

std::wstring Lower(std::wstring value);
std::wstring Utf8ToWide(const std::string& value);
std::string WideToUtf8(const std::wstring& value);
std::wstring ProcessPath(HANDLE process);
bool IsProtectedSystemName(const std::wstring& lower_name);
bool ReadVersionStrings(const std::wstring& path, std::wstring* original,
                        std::wstring* product, std::wstring* description);

}  // namespace amc_guard

#endif  // AMC_APP_GUARD_PROCESS_WATCHER_H_
