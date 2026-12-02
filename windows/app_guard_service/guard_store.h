#ifndef AMC_APP_GUARD_SERVICE_GUARD_STORE_H_
#define AMC_APP_GUARD_SERVICE_GUARD_STORE_H_

#include <windows.h>

#include <cstdint>
#include <string>
#include <vector>

#include "argon2.h"
#include "json.h"
#include "process_watcher.h"

namespace amc_guard_service {

// The App Guard password as an Argon2id hash. Only the service reads it; no
// pipe reply ever carries it.
struct Credential {
  std::vector<uint8_t> salt;
  std::vector<uint8_t> hash;
  Argon2Params params;
};

// Everything the person set in AMC, plus the failure counter.
struct GuardConfig {
  bool enabled = false;
  // GuardedApp.toJson objects from AMC, kept as they came (icons included).
  std::vector<Json> apps;
  bool has_credential = false;
  Credential credential;
  int failures = 0;
  // Lockout left when last saved. Counted down on the service's monotonic
  // clock and saved again, so neither moving the clock nor restarting ends a
  // lockout early.
  int64_t lock_remaining_ms = 0;
  bool relock_on_screen_lock = false;
  int max_unlock_minutes = 0;
  // Phase 2C. AppGuardPhone.toJson objects: the phones whose signed answers
  // open or end a frozen app. Set only through `configure`, which needs the
  // password, so a program running as the person cannot add its own key.
  std::vector<Json> phones;
  // Kept for AMC, which sends the alerts: "off", "failures" or "every".
  std::string alert_mode = "failures";
  int alert_after = 3;
};

// One line of the access log (AppGuardLogEntry in Dart). Never what was
// typed.
struct LogEntry {
  int64_t seq = 0;
  int64_t at_ms = 0;
  std::string kind;
  std::string app;
  std::string rule_id;
  int failures = 0;
  std::string by;
  bool relock = false;
  // "prompt", "settings" or "phone".
  std::string source = "prompt";
};

struct AllowedProcess {
  amc_guard::ProcessKey key;
  std::string rule_id;
};

// What must survive the service ending without warning: the processes it was
// holding (ended at the next start, never left frozen) and the ones already
// unlocked (left alone at the next start).
struct GuardState {
  std::vector<amc_guard::ProcessKey> holds;
  std::vector<AllowedProcess> allowed;
};

class GuardStore {
 public:
  // |protect| puts SYSTEM and Administrators alone on the directory's ACL and
  // owner; console mode, run as a normal user, leaves it as the user's own.
  GuardStore(std::wstring directory, bool protect);
  ~GuardStore();

  GuardStore(const GuardStore&) = delete;
  GuardStore& operator=(const GuardStore&) = delete;

  bool Prepare(std::string* error);
  const std::wstring& directory() const { return directory_; }

  bool LoadConfig(GuardConfig* config);
  bool SaveConfig(const GuardConfig& config);
  bool LoadState(GuardState* state);
  bool SaveState(const GuardState& state);
  // log.json: the newest entries, oldest first, and the last number given.
  bool LoadLog(std::vector<LogEntry>* entries, int64_t* last);
  bool SaveLog(const std::vector<LogEntry>& entries, int64_t last);

  static Json LogEntryToJson(const LogEntry& entry);

  // service.json, written by install_app_guard.ps1: where AMC is installed.
  std::wstring InstalledAmcPath();

  static Json CredentialToJson(const Credential& credential);
  static bool CredentialFromJson(const Json& json, Credential* credential);

 private:
  std::wstring directory_;
  bool protect_;
  // Held open without FILE_SHARE_DELETE while the service runs, so the
  // directory cannot be renamed away from under it.
  HANDLE lock_ = INVALID_HANDLE_VALUE;
};

// %ProgramData%\App Management Center\App Guard
std::wstring DefaultServiceDataDirectory();

}  // namespace amc_guard_service

#endif  // AMC_APP_GUARD_SERVICE_GUARD_STORE_H_
