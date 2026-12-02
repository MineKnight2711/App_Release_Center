#ifndef AMC_APP_GUARD_SERVICE_GUARD_CORE_H_
#define AMC_APP_GUARD_SERVICE_GUARD_CORE_H_

#include <windows.h>

#include <atomic>
#include <cstdint>
#include <deque>
#include <map>
#include <memory>
#include <mutex>
#include <set>
#include <string>
#include <thread>
#include <vector>

#include "guard_store.h"
#include "json.h"
#include "process_watcher.h"

namespace amc_guard_service {

// Who is on the other end of the pipe, as Windows reports it.
struct ClientInfo {
  DWORD pid = 0;
  ULONGLONG created = 0;
  DWORD session = 0;
  std::wstring image;
};

struct CoreSettings {
  // Console mode: run as the signed-in user, watch only this session, start
  // the prompt with CreateProcess instead of in another session.
  bool console = false;
  std::wstring data_directory;
  // app_management_center.exe, started as the prompt.
  std::wstring amc_path;
  // Passed to the prompt in console mode, so it talks to this pipe.
  std::wstring pipe_name;
  // How long a launch waits for its password before it is ended.
  ULONGLONG prompt_timeout_ms = 120 * 1000;
};

// The lock itself: rules and password from AMC, the native watcher, the
// queue of frozen apps and one prompt per signed-in session.
//
// Pipe requests (Handle) and session events arrive on their own threads; the
// watcher's events and every timer are handled on one worker thread.
class GuardCore {
 public:
  explicit GuardCore(CoreSettings settings);
  ~GuardCore();

  GuardCore(const GuardCore&) = delete;
  GuardCore& operator=(const GuardCore&) = delete;

  bool Start(std::string* error);
  void Stop();

  std::string Handle(const std::string& request, const ClientInfo& client);
  void OnSessionChange(DWORD event, DWORD session);
  void WakeWatcher();
  void SetEtwRunning(bool running) { etw_running_ = running; }

 private:
  struct Pending {
    int64_t hold_id = 0;
    std::string rule_id;
    DWORD pid = 0;
    DWORD session = 0;
    std::wstring name;
    std::wstring path;
    bool relock = false;
    // Phase 2C: what a phone signs to answer this hold. A new challenge is
    // issued kChallengeRotateMs before the current one ends; the previous
    // one is still accepted until its own end, so an answer signed just
    // before a rotation lands. Both go with the hold.
    std::string challenge;
    ULONGLONG challenge_expires = 0;
    std::string previous_challenge;
    ULONGLONG previous_expires = 0;
    ULONGLONG held_at = 0;
  };

  struct Prompt {
    int64_t hold_id = 0;
    HANDLE process = nullptr;
    DWORD pid = 0;
    ULONGLONG created = 0;
    // 0 when this hold does not time out (relocked app, locked screen).
    ULONGLONG deadline = 0;
    ULONGLONG relaunch_at = 0;
  };

  struct Token {
    std::string value;
    DWORD pid = 0;
    ULONGLONG created = 0;
    ULONGLONG expires = 0;
  };

  struct Unprotected {
    std::string rule_id;
    DWORD pid = 0;
    std::wstring path;
    std::string reason;
    ULONGLONG at = 0;
  };

  enum class Check { kOk, kWrong, kLocked, kNoPassword };

  // ---- worker -----------------------------------------------------------
  void Worker();
  void OnEvent(const amc_guard::Event& event);
  void Tick();

  // ---- holds and prompts (mutex_ held) -----------------------------------
  void ApplyWatcher(const std::set<std::string>& trust_rules,
                    const std::set<amc_guard::ProcessKey>& trust_processes);
  void PresentNext(DWORD session);
  bool LaunchPrompt(DWORD session, Prompt* prompt);
  void ArmTimeout(Prompt* prompt);
  void ClosePrompt(int64_t hold_id, DWORD keep_pid);
  void EndHold(int64_t hold_id, bool kill);
  const Pending* FindPending(int64_t hold_id) const;
  void SaveState();
  void SaveConfig();
  bool SessionLocked(DWORD session) const { return locked_sessions_.count(session) > 0; }
  void StartUnlockLimit(const std::string& rule_id);

  // ---- access log and phones (Phase 2C, mutex_ held) ------------------------
  void NewChallenge(Pending* hold);
  void RotateChallenges();
  std::string AppNameFor(const std::string& rule_id, const std::wstring& fallback) const;
  void AddLog(const char* kind, const Pending* hold, const char* source, int failures = 0,
              const std::string& by = std::string());
  // Logs what a password check answered.
  void LogCheck(Check check, const Pending* hold, const char* source);

  // ---- password -----------------------------------------------------------
  // Checks |password| against the stored hash, counting a miss. Serialised,
  // so two prompts cannot race the counter.
  Check CheckPassword(const std::string& password, Json* reply);
  void LockoutInfo(Json* reply);
  bool CreateCredential(const std::string& password, Credential* credential);
  std::string NewToken(const ClientInfo& client);
  bool TokenValid(const std::string& token, const ClientInfo& client);

  // ---- requests -------------------------------------------------------------
  Json OpHello(const ClientInfo& client);
  Json OpStatus(const Json& request);
  Json OpLogin(const Json& request, const ClientInfo& client);
  Json OpSetup(const Json& request, const ClientInfo& client);
  Json OpConfigure(const Json& request, const ClientInfo& client);
  Json OpSetPassword(const Json& request, const ClientInfo& client);
  Json OpUnlock(const Json& request, const ClientInfo& client);
  Json OpCancel(const Json& request);
  Json OpPrompt(const Json& request);
  Json OpVerify(const Json& request);
  Json OpRelock(const Json& request, const ClientInfo& client);
  Json OpAuthorizeUninstall(const Json& request, const ClientInfo& client);
  Json OpUninstallStatus();
  Json OpLog(const Json& request);
  Json OpPhoneDecision(const Json& request);
  // Applies the optional settings fields of a setup/configure request.
  bool ReadSettings(const Json& request, std::string* error);

  CoreSettings settings_;
  GuardStore store_;
  std::unique_ptr<amc_guard::ProcessWatcher> watcher_;

  std::mutex mutex_;
  GuardConfig config_;
  std::vector<Pending> pending_;
  std::map<DWORD, Prompt> prompts_;
  std::set<DWORD> locked_sessions_;
  std::set<std::string> unlocked_;
  std::map<std::string, ULONGLONG> unlock_deadlines_;
  std::deque<Unprotected> unprotected_;
  // The newest log entries, oldest first, and the last number given out.
  std::deque<LogEntry> log_;
  int64_t log_last_ = 0;
  std::vector<Token> tokens_;
  std::vector<amc_guard::ProcessKey> amc_roots_;
  ULONGLONG lock_until_ = 0;
  ULONGLONG uninstall_until_ = 0;
  ULONGLONG next_state_save_ = 0;
  ULONGLONG next_lock_save_ = 0;

  std::mutex auth_mutex_;

  std::mutex queue_mutex_;
  std::vector<amc_guard::Event> queue_;
  HANDLE signal_ = nullptr;
  HANDLE stop_ = nullptr;
  std::thread worker_;
  std::atomic<bool> etw_running_{false};
  bool started_ = false;
};

// Wrong passwords allowed before the first wait, and the wait after
// |failures| misses: 30 s doubling to 15 minutes (as appGuardLockout in Dart).
int64_t LockoutMs(int failures);

}  // namespace amc_guard_service

#endif  // AMC_APP_GUARD_SERVICE_GUARD_CORE_H_
