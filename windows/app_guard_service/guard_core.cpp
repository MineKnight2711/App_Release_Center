#include "guard_core.h"

#include <userenv.h>
#include <wtsapi32.h>

#include <algorithm>

#include "argon2.h"
#include "phone_crypto.h"
#include "util.h"

namespace amc_guard_service {
namespace {

using amc_guard::Event;
using amc_guard::ProcessKey;
using amc_guard::Utf8ToWide;
using amc_guard::WideToUtf8;

constexpr ULONGLONG kTokenLifetimeMs = 15 * 60 * 1000;
constexpr ULONGLONG kUninstallWindowMs = 3 * 60 * 1000;
constexpr ULONGLONG kRelaunchMs = 3 * 1000;
constexpr ULONGLONG kLaunchRetryMs = 10 * 1000;
constexpr ULONGLONG kStateSaveMs = 15 * 1000;
constexpr int64_t kMaxLockoutMs = 15 * 60 * 1000;
constexpr size_t kMaxTokens = 8;
constexpr size_t kMaxUnprotected = 20;
constexpr int kFreeTries = 5;
constexpr size_t kMinPasswordLength = 4;
constexpr ULONGLONG kChallengeLifetimeMs = 5 * 60 * 1000;
constexpr ULONGLONG kChallengeRotateMs = 2 * 60 * 1000;
// How far ahead a phone may date its answer (AppGuardPhoneDecision.maxLifetime).
constexpr int64_t kMaxDecisionLifetimeMs = 2 * 60 * 1000;
constexpr size_t kMaxLog = 200;

ULONGLONG Now() { return GetTickCount64(); }

Json Error(const char* code, const std::string& message = std::string()) {
  Json reply = Json::Object().Set("ok", false).Set("error", code);
  if (!message.empty()) reply.Set("message", message);
  return reply;
}

Json Ok() { return Json::Object().Set("ok", true); }

ULONGLONG CreationTimeOf(HANDLE process) {
  FILETIME created{}, exited{}, kernel{}, user{};
  if (!GetProcessTimes(process, &created, &exited, &kernel, &user)) return 0;
  return (static_cast<ULONGLONG>(created.dwHighDateTime) << 32) | created.dwLowDateTime;
}

bool Alive(const ProcessKey& key) {
  HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE, FALSE, key.pid);
  if (!process) return false;
  const bool alive =
      CreationTimeOf(process) == key.created && WaitForSingleObject(process, 0) == WAIT_TIMEOUT;
  CloseHandle(process);
  return alive;
}

size_t Utf8Length(const std::string& text) {
  size_t count = 0;
  for (const char c : text) {
    if ((static_cast<unsigned char>(c) & 0xC0) != 0x80) ++count;
  }
  return count;
}

bool Refused(const std::wstring& lower_name) {
  return amc_guard::IsProtectedSystemName(lower_name) ||
         lower_name == L"app_management_center.exe" || lower_name == L"amc_app_guard_service.exe";
}

// The same rule GuardedApp.toRule builds in Dart: the version match only
// with a product name to pair it with.
bool RuleFromApp(const Json& app, amc_guard::Rule* rule) {
  rule->id = app["id"].AsString();
  rule->exe = amc_guard::Lower(Utf8ToWide(app["exeName"].AsString()));
  rule->product = amc_guard::Lower(Utf8ToWide(app["productName"].AsString()));
  rule->original = rule->product.empty()
                       ? std::wstring()
                       : amc_guard::Lower(Utf8ToWide(app["originalFileName"].AsString()));
  if (rule->id.empty()) return false;
  if (!rule->exe.empty() && Refused(rule->exe)) return false;
  if (!rule->original.empty() && Refused(rule->original)) rule->original.clear();
  return !rule->exe.empty() || !rule->original.empty();
}

Json WithoutKey(const Json& object, const char* key) {
  Json copy = Json::Object();
  for (const auto& member : object.Members()) {
    if (member.first != key) copy.Set(member.first, member.second);
  }
  return copy;
}

std::set<std::string> TrustRules(const Json& request) {
  std::set<std::string> rules;
  for (const auto& id : request["trustRules"].Items()) {
    if (!id.AsString().empty()) rules.insert(id.AsString());
  }
  return rules;
}

std::set<ProcessKey> TrustProcesses(const Json& request) {
  std::set<ProcessKey> processes;
  for (const auto& item : request["trustProcesses"].Items()) {
    ProcessKey key;
    key.pid = static_cast<DWORD>(item["pid"].AsInt());
    key.created = static_cast<ULONGLONG>(item["created"].AsInt());
    if (key.pid != 0) processes.insert(key);
  }
  return processes;
}

}  // namespace

int64_t LockoutMs(int failures) {
  if (failures < kFreeTries) return 0;
  const int doublings = std::min(failures - kFreeTries, 5);
  return std::min<int64_t>(30000LL << doublings, kMaxLockoutMs);
}

GuardCore::GuardCore(CoreSettings settings)
    : settings_(std::move(settings)), store_(settings_.data_directory, !settings_.console) {
  signal_ = CreateEventW(nullptr, FALSE, FALSE, nullptr);
  stop_ = CreateEventW(nullptr, TRUE, FALSE, nullptr);
}

GuardCore::~GuardCore() {
  Stop();
  if (signal_) CloseHandle(signal_);
  if (stop_) CloseHandle(stop_);
}

bool GuardCore::Start(std::string* error) {
  if (started_) return true;
  if (!store_.Prepare(error)) return false;
  if (!Argon2SelfTest(false)) {
    *error = "Argon2id self-test failed";
    return false;
  }
  store_.LoadConfig(&config_);
  {
    std::vector<LogEntry> entries;
    store_.LoadLog(&entries, &log_last_);
    for (auto& entry : entries) log_.push_back(std::move(entry));
    while (log_.size() > kMaxLog) log_.pop_front();
  }
  if (config_.lock_remaining_ms > 0) {
    lock_until_ = Now() + static_cast<ULONGLONG>(std::min(config_.lock_remaining_ms, kMaxLockoutMs));
  }

  // Whatever a previous run was holding never got its password: end it
  // rather than leave it frozen for good.
  GuardState state;
  store_.LoadState(&state);
  for (const auto& key : state.holds) {
    HANDLE process =
        OpenProcess(PROCESS_TERMINATE | PROCESS_QUERY_LIMITED_INFORMATION, FALSE, key.pid);
    if (!process) continue;
    if (CreationTimeOf(process) == key.created) {
      TerminateProcess(process, 1);
      Log("ended pid %lu, frozen by the previous run", key.pid);
    }
    CloseHandle(process);
  }

  amc_guard::WatcherOptions options;
  options.all_user_sessions = !settings_.console;
  options.window_hook = settings_.console;
  watcher_ = std::make_unique<amc_guard::ProcessWatcher>(
      [this](Event event) {
        {
          std::lock_guard<std::mutex> lock(queue_mutex_);
          queue_.push_back(std::move(event));
        }
        SetEvent(signal_);
      },
      options);

  {
    std::lock_guard<std::mutex> lock(mutex_);
    // Apps the person had unlocked stay unlocked across a restart.
    std::set<ProcessKey> trust;
    for (const auto& allowed : state.allowed) {
      trust.insert(allowed.key);
      if (!allowed.rule_id.empty() && Alive(allowed.key)) unlocked_.insert(allowed.rule_id);
    }
    ApplyWatcher({}, trust);
    for (const auto& rule : unlocked_) StartUnlockLimit(rule);
    // The first scan has not run yet; saving now would forget the unlocked
    // processes if the service died in the next second.
    next_state_save_ = Now() + 2000;
  }
  worker_ = std::thread([this] { Worker(); });
  started_ = true;
  Log("App Guard core started (%s, %zu apps, %s)", settings_.console ? "console" : "service",
      config_.apps.size(), config_.enabled ? "on" : "off");
  return true;
}

void GuardCore::Stop() {
  if (!started_) return;
  SetEvent(stop_);
  if (worker_.joinable()) worker_.join();
  std::lock_guard<std::mutex> lock(mutex_);
  GuardState state;
  for (const auto& allowed : watcher_->Snapshot().allowed) {
    state.allowed.push_back(AllowedProcess{allowed.key, allowed.rule_id});
  }
  // Ends every process still waiting for a password.
  watcher_.reset();
  store_.SaveState(state);
  for (auto& [session, prompt] : prompts_) {
    if (prompt.process) {
      TerminateProcess(prompt.process, 0);
      CloseHandle(prompt.process);
    }
  }
  prompts_.clear();
  pending_.clear();
  const ULONGLONG now = Now();
  config_.lock_remaining_ms = lock_until_ > now ? static_cast<int64_t>(lock_until_ - now) : 0;
  SaveConfig();
  started_ = false;
  Log("App Guard core stopped");
}

void GuardCore::WakeWatcher() {
  // Called from the ETW thread, which is stopped before the core.
  if (watcher_) watcher_->Wake();
}

// ---- worker -------------------------------------------------------------

void GuardCore::Worker() {
  const HANDLE handles[2] = {stop_, signal_};
  while (true) {
    const DWORD result = WaitForMultipleObjects(2, handles, FALSE, 250);
    if (result == WAIT_OBJECT_0) break;
    std::vector<Event> events;
    {
      std::lock_guard<std::mutex> lock(queue_mutex_);
      events.swap(queue_);
    }
    std::lock_guard<std::mutex> lock(mutex_);
    for (const auto& event : events) OnEvent(event);
    Tick();
  }
}

void GuardCore::OnEvent(const Event& event) {
  switch (event.kind) {
    case Event::Kind::kHeld: {
      if (FindPending(event.hold_id)) return;
      Pending hold;
      hold.hold_id = event.hold_id;
      hold.rule_id = event.rule_id;
      hold.pid = event.pid;
      hold.session = event.session;
      hold.name = event.name;
      hold.path = event.path;
      hold.relock = event.relock;
      hold.held_at = Now();
      NewChallenge(&hold);
      pending_.push_back(hold);
      AddLog("held", &pending_.back(), "prompt");
      unlocked_.erase(event.rule_id);
      unlock_deadlines_.erase(event.rule_id);
      Log("held %s (pid %lu, session %lu, hold %lld%s)", WideToUtf8(event.name).c_str(),
          event.pid, event.session, static_cast<long long>(event.hold_id),
          event.relock ? ", relock" : "");
      PresentNext(event.session);
      SaveState();
      break;
    }
    case Event::Kind::kHoldEnded: {
      const Pending* hold = FindPending(event.hold_id);
      if (!hold) return;
      const DWORD session = hold->session;
      Log("hold %lld ended: %s", static_cast<long long>(event.hold_id), event.reason.c_str());
      pending_.erase(std::remove_if(pending_.begin(), pending_.end(),
                                    [&](const Pending& p) { return p.hold_id == event.hold_id; }),
                     pending_.end());
      ClosePrompt(event.hold_id, 0);
      PresentNext(session);
      SaveState();
      break;
    }
    case Event::Kind::kRelocked:
      unlocked_.erase(event.rule_id);
      unlock_deadlines_.erase(event.rule_id);
      break;
    case Event::Kind::kUnprotected: {
      Unprotected miss;
      miss.rule_id = event.rule_id;
      miss.pid = event.pid;
      miss.path = event.path;
      miss.reason = event.reason;
      miss.at = Now();
      unprotected_.push_front(miss);
      while (unprotected_.size() > kMaxUnprotected) unprotected_.pop_back();
      Log("could not freeze pid %lu: %s", event.pid, event.reason.c_str());
      break;
    }
  }
}

void GuardCore::Tick() {
  const ULONGLONG now = Now();
  std::vector<int64_t> to_kill;
  std::vector<DWORD> to_present;
  for (auto it = prompts_.begin(); it != prompts_.end();) {
    const DWORD session = it->first;
    Prompt& prompt = it->second;
    const Pending* hold = FindPending(prompt.hold_id);
    if (!hold) {
      if (prompt.process) {
        TerminateProcess(prompt.process, 0);
        CloseHandle(prompt.process);
      }
      it = prompts_.erase(it);
      to_present.push_back(session);
      continue;
    }
    if (prompt.process && WaitForSingleObject(prompt.process, 0) == WAIT_OBJECT_0) {
      CloseHandle(prompt.process);
      prompt.process = nullptr;
      prompt.pid = 0;
      if (hold->relock) {
        // An app frozen while open may hold the person's work: ask again
        // instead of ending it.
        prompt.relaunch_at = now + kRelaunchMs;
      } else {
        // Closing the prompt is Cancel, as in AMC.
        Log("prompt for hold %lld closed without an answer", static_cast<long long>(prompt.hold_id));
        AddLog("cancelled", hold, "prompt");
        prompt.deadline = 0;
        to_kill.push_back(prompt.hold_id);
      }
    }
    if (!prompt.process && prompt.relaunch_at != 0 && now >= prompt.relaunch_at) {
      LaunchPrompt(session, &prompt);
    }
    if (prompt.deadline != 0 && now >= prompt.deadline) {
      Log("hold %lld timed out", static_cast<long long>(prompt.hold_id));
      AddLog("timedOut", hold, "prompt");
      prompt.deadline = 0;
      to_kill.push_back(prompt.hold_id);
    }
    ++it;
  }
  for (const int64_t id : to_kill) EndHold(id, true);
  for (const DWORD session : to_present) PresentNext(session);
  RotateChallenges();

  for (auto it = unlock_deadlines_.begin(); it != unlock_deadlines_.end();) {
    if (now < it->second) {
      ++it;
      continue;
    }
    const std::string rule = it->first;
    it = unlock_deadlines_.erase(it);
    if (unlocked_.count(rule) && config_.enabled && watcher_) {
      Log("unlock time limit reached; relocking");
      watcher_->Relock({rule});
    }
  }

  tokens_.erase(std::remove_if(tokens_.begin(), tokens_.end(),
                               [&](const Token& t) { return t.expires <= now; }),
                tokens_.end());

  if (lock_until_ != 0 && now >= lock_until_) {
    lock_until_ = 0;
    config_.lock_remaining_ms = 0;
    SaveConfig();
  } else if (lock_until_ != 0 && now >= next_lock_save_) {
    config_.lock_remaining_ms = static_cast<int64_t>(lock_until_ - now);
    SaveConfig();
    next_lock_save_ = now + 5000;
  }

  if (now >= next_state_save_) {
    SaveState();
    const size_t before = amc_roots_.size();
    amc_roots_.erase(std::remove_if(amc_roots_.begin(), amc_roots_.end(),
                                    [](const ProcessKey& key) { return !Alive(key); }),
                     amc_roots_.end());
    if (amc_roots_.size() != before) watcher_->SetExemptRoots(amc_roots_);
  }
}

// ---- holds and prompts ----------------------------------------------------

void GuardCore::ApplyWatcher(const std::set<std::string>& trust_rules,
                             const std::set<ProcessKey>& trust_processes) {
  std::vector<amc_guard::Rule> rules;
  std::set<std::string> live;
  for (const auto& app : config_.apps) {
    if (!app["enabled"].AsBool(true)) continue;
    amc_guard::Rule rule;
    if (RuleFromApp(app, &rule)) {
      live.insert(rule.id);
      rules.push_back(std::move(rule));
    }
  }
  const bool enabled = config_.enabled && config_.has_credential;
  const bool active = enabled && !rules.empty();
  std::set<std::string> trust;
  for (const auto& id : trust_rules) {
    if (live.count(id)) trust.insert(id);
  }
  watcher_->Configure(enabled, std::move(rules), trust, trust_processes, true);

  // The watcher let go of every hold whose rule went away.
  std::set<DWORD> sessions;
  for (auto it = pending_.begin(); it != pending_.end();) {
    if (active && live.count(it->rule_id)) {
      ++it;
      continue;
    }
    sessions.insert(it->session);
    ClosePrompt(it->hold_id, 0);
    it = pending_.erase(it);
  }
  for (const DWORD session : sessions) PresentNext(session);
  if (!active) {
    unlocked_.clear();
    unlock_deadlines_.clear();
  } else {
    for (auto it = unlocked_.begin(); it != unlocked_.end();) {
      it = live.count(*it) ? std::next(it) : unlocked_.erase(it);
    }
    for (const auto& id : trust) unlocked_.insert(id);
  }
  next_state_save_ = Now() + 500;
}

const GuardCore::Pending* GuardCore::FindPending(int64_t hold_id) const {
  for (const auto& hold : pending_) {
    if (hold.hold_id == hold_id) return &hold;
  }
  return nullptr;
}

void GuardCore::PresentNext(DWORD session) {
  if (prompts_.count(session)) return;
  for (const auto& hold : pending_) {
    if (hold.session != session) continue;
    Prompt prompt;
    prompt.hold_id = hold.hold_id;
    LaunchPrompt(session, &prompt);
    prompts_[session] = prompt;
    ArmTimeout(&prompts_[session]);
    return;
  }
}

void GuardCore::ArmTimeout(Prompt* prompt) {
  const Pending* hold = FindPending(prompt->hold_id);
  // Nobody can answer behind a locked screen, and an app frozen again while
  // open may hold the person's work: neither times out into a kill.
  prompt->deadline = (hold && !hold->relock && !SessionLocked(hold->session))
                         ? Now() + settings_.prompt_timeout_ms
                         : 0;
}

bool GuardCore::LaunchPrompt(DWORD session, Prompt* prompt) {
  prompt->relaunch_at = 0;
  const std::wstring& amc = settings_.amc_path;
  if (amc.empty() || GetFileAttributesW(amc.c_str()) == INVALID_FILE_ATTRIBUTES) {
    Log("cannot show the prompt: AMC is not at '%s'", WideToUtf8(amc).c_str());
    prompt->relaunch_at = Now() + kLaunchRetryMs;
    return false;
  }
  std::wstring command = L"\"" + amc + L"\" --app-guard-prompt-standalone --app-guard-hold=" +
                         std::to_wstring(prompt->hold_id);
  if (settings_.console) command += L" --app-guard-service-pipe=" + settings_.pipe_name;
  const std::wstring directory = DirectoryOf(amc);
  wchar_t desktop[] = L"winsta0\\default";
  STARTUPINFOW startup{};
  startup.cb = sizeof(startup);
  startup.lpDesktop = desktop;
  PROCESS_INFORMATION info{};
  BOOL ok = FALSE;
  if (settings_.console) {
    ok = CreateProcessW(amc.c_str(), command.data(), nullptr, nullptr, FALSE, 0, nullptr,
                        directory.c_str(), &startup, &info);
  } else {
    // The person's own token in the session the app was started in: the
    // prompt runs as them, never as SYSTEM.
    HANDLE token = nullptr;
    if (!WTSQueryUserToken(session, &token)) {
      Log("no user token for session %lu (error %lu)", session, GetLastError());
      prompt->relaunch_at = Now() + kLaunchRetryMs;
      return false;
    }
    LPVOID environment = nullptr;
    CreateEnvironmentBlock(&environment, token, FALSE);
    ok = CreateProcessAsUserW(token, amc.c_str(), command.data(), nullptr, nullptr, FALSE,
                              CREATE_UNICODE_ENVIRONMENT, environment, directory.c_str(),
                              &startup, &info);
    if (environment) DestroyEnvironmentBlock(environment);
    CloseHandle(token);
  }
  if (!ok) {
    Log("cannot start the prompt (error %lu)", GetLastError());
    prompt->relaunch_at = Now() + kLaunchRetryMs;
    return false;
  }
  CloseHandle(info.hThread);
  prompt->process = info.hProcess;
  prompt->pid = info.dwProcessId;
  prompt->created = CreationTimeOf(info.hProcess);
  Log("prompt pid %lu for hold %lld in session %lu", info.dwProcessId,
      static_cast<long long>(prompt->hold_id), session);
  return true;
}

void GuardCore::ClosePrompt(int64_t hold_id, DWORD keep_pid) {
  for (auto it = prompts_.begin(); it != prompts_.end(); ++it) {
    if (it->second.hold_id != hold_id) continue;
    if (it->second.process) {
      // The prompt that sent the right password closes itself.
      if (it->second.pid != keep_pid) TerminateProcess(it->second.process, 0);
      CloseHandle(it->second.process);
    }
    prompts_.erase(it);
    return;
  }
}

void GuardCore::EndHold(int64_t hold_id, bool kill) {
  const Pending* hold = FindPending(hold_id);
  if (!hold) return;
  const DWORD session = hold->session;
  if (kill && watcher_) watcher_->Kill(hold_id);
  pending_.erase(std::remove_if(pending_.begin(), pending_.end(),
                                [&](const Pending& p) { return p.hold_id == hold_id; }),
                 pending_.end());
  ClosePrompt(hold_id, 0);
  PresentNext(session);
  SaveState();
}

void GuardCore::StartUnlockLimit(const std::string& rule_id) {
  unlock_deadlines_.erase(rule_id);
  if (config_.max_unlock_minutes > 0) {
    unlock_deadlines_[rule_id] =
        Now() + static_cast<ULONGLONG>(config_.max_unlock_minutes) * 60 * 1000;
  }
}

void GuardCore::SaveState() {
  if (!watcher_) return;
  GuardState state;
  const amc_guard::Status status = watcher_->Snapshot();
  for (const auto& hold : status.holds) {
    for (const auto& key : hold.keys) state.holds.push_back(key);
  }
  for (const auto& allowed : status.allowed) {
    state.allowed.push_back(AllowedProcess{allowed.key, allowed.rule_id});
  }
  store_.SaveState(state);
  next_state_save_ = Now() + kStateSaveMs;
}

void GuardCore::SaveConfig() { store_.SaveConfig(config_); }

// ---- sessions ---------------------------------------------------------------

void GuardCore::OnSessionChange(DWORD event, DWORD session) {
  std::lock_guard<std::mutex> lock(mutex_);
  if (!watcher_) return;
  switch (event) {
    case WTS_SESSION_LOCK: {
      locked_sessions_.insert(session);
      for (auto& [prompt_session, prompt] : prompts_) {
        if (prompt_session == session) prompt.deadline = 0;
      }
      if (config_.enabled && config_.has_credential && config_.relock_on_screen_lock &&
          !unlocked_.empty()) {
        const int count = watcher_->Relock({}, session);
        Log("screen locked in session %lu; relocked %d apps", session, count);
      }
      break;
    }
    case WTS_SESSION_UNLOCK:
      locked_sessions_.erase(session);
      for (auto& [prompt_session, prompt] : prompts_) {
        if (prompt_session == session) ArmTimeout(&prompt);
      }
      break;
    case WTS_SESSION_LOGOFF: {
      locked_sessions_.erase(session);
      const auto prompt = prompts_.find(session);
      if (prompt != prompts_.end()) {
        if (prompt->second.process) CloseHandle(prompt->second.process);
        prompts_.erase(prompt);
      }
      break;
    }
    default:
      break;
  }
}

// ---- password -------------------------------------------------------------

void GuardCore::LockoutInfo(Json* reply) {
  const ULONGLONG now = Now();
  if (lock_until_ <= now) return;
  const int64_t remaining = static_cast<int64_t>(lock_until_ - now);
  reply->Set("lockedForMs", Json(remaining)).Set("lockedUntilMs", Json(WallNowMs() + remaining));
}

GuardCore::Check GuardCore::CheckPassword(const std::string& password, Json* reply) {
  std::lock_guard<std::mutex> serial(auth_mutex_);
  Credential credential;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!config_.has_credential) {
      *reply = Error("no_password");
      return Check::kNoPassword;
    }
    if (lock_until_ > Now()) {
      *reply = Error("locked");
      LockoutInfo(reply);
      return Check::kLocked;
    }
    credential = config_.credential;
  }
  std::vector<uint8_t> tag;
  const std::vector<uint8_t> bytes(password.begin(), password.end());
  const bool right =
      Argon2id(bytes, credential.salt, credential.params, credential.hash.size(), &tag) &&
      SameBytes(tag, credential.hash);
  if (!tag.empty()) SecureZeroMemory(tag.data(), tag.size());

  std::lock_guard<std::mutex> lock(mutex_);
  if (right) {
    config_.failures = 0;
    lock_until_ = 0;
    config_.lock_remaining_ms = 0;
    SaveConfig();
    *reply = Ok();
    return Check::kOk;
  }
  config_.failures += 1;
  const int64_t wait = LockoutMs(config_.failures);
  if (wait > 0) {
    lock_until_ = Now() + static_cast<ULONGLONG>(wait);
    config_.lock_remaining_ms = wait;
    next_lock_save_ = Now() + 5000;
  }
  SaveConfig();
  *reply = Error("wrong")
               .Set("failures", config_.failures)
               .Set("triesLeft", config_.failures < kFreeTries ? kFreeTries - config_.failures : 1);
  LockoutInfo(reply);
  Log("wrong App Guard password (%d in a row)", config_.failures);
  return Check::kWrong;
}

bool GuardCore::CreateCredential(const std::string& password, Credential* credential) {
  Credential fresh;
  if (!RandomBytes(16, &fresh.salt)) return false;
  fresh.params = Argon2Params();  // SafeKdfParams.standard: 64 MiB, 3 passes, 1 lane
  const std::vector<uint8_t> bytes(password.begin(), password.end());
  if (!Argon2id(bytes, fresh.salt, fresh.params, 32, &fresh.hash)) return false;
  *credential = std::move(fresh);
  return true;
}

std::string GuardCore::NewToken(const ClientInfo& client) {
  std::vector<uint8_t> bytes;
  if (!RandomBytes(16, &bytes)) return {};
  Token token;
  token.value = HexEncode(bytes);
  token.pid = client.pid;
  token.created = client.created;
  token.expires = Now() + kTokenLifetimeMs;
  tokens_.push_back(token);
  if (tokens_.size() > kMaxTokens) tokens_.erase(tokens_.begin());
  return token.value;
}

bool GuardCore::TokenValid(const std::string& value, const ClientInfo& client) {
  if (value.size() != 32) return false;
  const ULONGLONG now = Now();
  for (auto& token : tokens_) {
    // Bound to the AMC process that typed the password.
    if (token.value == value && token.pid == client.pid && token.created == client.created &&
        token.expires > now) {
      token.expires = now + kTokenLifetimeMs;
      return true;
    }
  }
  return false;
}

// ---- requests -------------------------------------------------------------

std::string GuardCore::Handle(const std::string& request, const ClientInfo& client) {
  Json json;
  if (!Json::Parse(request, &json) || !json.IsObject()) return Error("bad_request").Dump();
  const std::string& op = json["op"].AsString();
  // Who asked for what, never with what: requests may carry the password.
  // hello and status are polled by the page and left out.
  if (op != "hello" && op != "status" && op != "log") {
    Log("%s from pid %lu (%s)", op.c_str(), client.pid,
        WideToUtf8(FileNameOf(client.image)).c_str());
  }
  Json reply;
  if (op == "hello") reply = OpHello(client);
  else if (op == "status") reply = OpStatus(json);
  else if (op == "login") reply = OpLogin(json, client);
  else if (op == "setup") reply = OpSetup(json, client);
  else if (op == "configure") reply = OpConfigure(json, client);
  else if (op == "setPassword") reply = OpSetPassword(json, client);
  else if (op == "unlock") reply = OpUnlock(json, client);
  else if (op == "cancel") reply = OpCancel(json);
  else if (op == "prompt") reply = OpPrompt(json);
  else if (op == "verify") reply = OpVerify(json);
  else if (op == "relock") reply = OpRelock(json, client);
  else if (op == "authorizeUninstall") reply = OpAuthorizeUninstall(json, client);
  else if (op == "uninstallStatus") reply = OpUninstallStatus();
  else if (op == "log") reply = OpLog(json);
  else if (op == "phoneDecision") reply = OpPhoneDecision(json);
  else reply = Error("unknown_op");
  return reply.Dump();
}

Json GuardCore::OpHello(const ClientInfo& client) {
  std::lock_guard<std::mutex> lock(mutex_);
  // AMC's own tree (git, PowerShell, Flutter) is never frozen. Only the AMC
  // the installer recorded counts, and only once it says hello itself.
  const std::wstring image = amc_guard::Lower(client.image);
  const bool amc = FileNameOf(image) == L"app_management_center.exe" &&
                   (settings_.console || image == amc_guard::Lower(settings_.amc_path));
  if (amc && watcher_) {
    const ProcessKey key{client.pid, client.created};
    bool known = false;
    for (const auto& root : amc_roots_) known = known || (root.pid == key.pid && root.created == key.created);
    if (!known) {
      amc_roots_.erase(std::remove_if(amc_roots_.begin(), amc_roots_.end(),
                                      [](const ProcessKey& k) { return !Alive(k); }),
                       amc_roots_.end());
      amc_roots_.push_back(key);
      watcher_->SetExemptRoots(amc_roots_);
      Log("AMC pid %lu said hello", client.pid);
    }
  }
  return Ok()
      .Set("version", 1)
      .Set("mode", settings_.console ? "console" : "service")
      .Set("hasPassword", config_.has_credential)
      .Set("enabled", config_.enabled)
      .Set("exempt", amc);
}

Json GuardCore::OpStatus(const Json& request) {
  const bool icons = request["icons"].AsBool(false);
  std::lock_guard<std::mutex> lock(mutex_);
  const ULONGLONG now = Now();
  Json apps = Json::Array();
  for (const auto& app : config_.apps) apps.Push(icons ? app : WithoutKey(app, "icon"));
  Json pending = Json::Array();
  for (const auto& hold : pending_) {
    pending.Push(Json::Object()
                     .Set("holdId", Json(hold.hold_id))
                     .Set("ruleId", hold.rule_id)
                     .Set("pid", Json(static_cast<int64_t>(hold.pid)))
                     .Set("session", Json(static_cast<int64_t>(hold.session)))
                     .Set("name", WideToUtf8(hold.name))
                     .Set("path", WideToUtf8(hold.path))
                     .Set("relock", hold.relock)
                     .Set("challenge", hold.challenge)
                     .Set("challengeExpiresInMs",
                          Json(static_cast<int64_t>(
                              hold.challenge_expires > now ? hold.challenge_expires - now : 0)))
                     .Set("heldForMs", Json(static_cast<int64_t>(now - hold.held_at))));
  }
  Json unlocked = Json::Array();
  for (const auto& rule : unlocked_) unlocked.Push(rule);
  Json unprotected = Json::Array();
  for (const auto& miss : unprotected_) {
    unprotected.Push(Json::Object()
                         .Set("ruleId", miss.rule_id)
                         .Set("pid", Json(static_cast<int64_t>(miss.pid)))
                         .Set("path", WideToUtf8(miss.path))
                         .Set("reason", miss.reason)
                         .Set("ageMs", Json(static_cast<int64_t>(now - miss.at))));
  }
  Json reply = Ok()
                   .Set("version", 1)
                   .Set("mode", settings_.console ? "console" : "service")
                   .Set("enabled", config_.enabled)
                   .Set("hasPassword", config_.has_credential)
                   .Set("relockOnScreenLock", config_.relock_on_screen_lock)
                   .Set("maxUnlockMinutes", config_.max_unlock_minutes)
                   .Set("failures", config_.failures)
                   .Set("apps", apps)
                   .Set("pending", pending)
                   .Set("unlocked", unlocked)
                   .Set("unprotected", unprotected)
                   .Set("etw", etw_running_.load())
                   .Set("watching", watcher_ ? watcher_->Snapshot().running : false);
  Json phones = Json::Array();
  for (const auto& phone : config_.phones) phones.Push(phone);
  reply.Set("phones", phones)
      .Set("alertMode", config_.alert_mode)
      .Set("alertAfter", config_.alert_after)
      .Set("logLast", Json(log_last_));
  LockoutInfo(&reply);
  return reply;
}

Json GuardCore::OpLogin(const Json& request, const ClientInfo& client) {
  Json reply;
  const Check check = CheckPassword(request["password"].AsString(), &reply);
  std::lock_guard<std::mutex> lock(mutex_);
  LogCheck(check, nullptr, "settings");
  if (check != Check::kOk) return reply;
  return Ok()
      .Set("token", NewToken(client))
      .Set("expiresInMs", Json(static_cast<int64_t>(kTokenLifetimeMs)));
}

bool GuardCore::ReadSettings(const Json& request, std::string* error) {
  if (request.Has("apps")) {
    if (!request["apps"].IsArray()) {
      *error = "apps must be a list";
      return false;
    }
    std::vector<Json> apps;
    for (const auto& app : request["apps"].Items()) {
      if (!app.IsObject() || app["id"].AsString().empty()) {
        *error = "every app needs an id";
        return false;
      }
      apps.push_back(app);
    }
    config_.apps = std::move(apps);
  }
  if (request.Has("relockOnScreenLock")) {
    config_.relock_on_screen_lock = request["relockOnScreenLock"].AsBool();
  }
  if (request.Has("maxUnlockMinutes")) {
    const int64_t limit = request["maxUnlockMinutes"].AsInt(-1);
    if (limit != 0 && limit != 15 && limit != 30 && limit != 60 && limit != 120) {
      *error = "maxUnlockMinutes must be 0, 15, 30, 60 or 120";
      return false;
    }
    config_.max_unlock_minutes = static_cast<int>(limit);
  }
  if (request.Has("phones")) {
    if (!request["phones"].IsArray()) {
      *error = "phones must be a list";
      return false;
    }
    std::vector<Json> phones;
    for (const auto& phone : request["phones"].Items()) {
      std::vector<uint8_t> key;
      // A phone is only as good as its key: refuse one whose id does not
      // match it, rather than trust a label.
      if (!phone.IsObject() || !Base64UrlDecode(phone["signPublicKey"].AsString(), &key) ||
          key.size() != 65 || key[0] != 0x04 || PhoneKeyId(key) != phone["keyId"].AsString()) {
        *error = "every phone needs a P-256 key and its key id";
        return false;
      }
      phones.push_back(phone);
    }
    config_.phones = std::move(phones);
  }
  if (request.Has("alertMode")) {
    const std::string& mode = request["alertMode"].AsString();
    if (mode != "off" && mode != "failures" && mode != "every") {
      *error = "alertMode must be off, failures or every";
      return false;
    }
    config_.alert_mode = mode;
  }
  if (request.Has("alertAfter")) {
    const int64_t after = request["alertAfter"].AsInt(-1);
    if (after < 1 || after > 20) {
      *error = "alertAfter must be 1 to 20";
      return false;
    }
    config_.alert_after = static_cast<int>(after);
  }
  if (request.Has("enabled")) config_.enabled = request["enabled"].AsBool();
  return true;
}

Json GuardCore::OpSetup(const Json& request, const ClientInfo& client) {
  const std::string& password = request["password"].AsString();
  if (Utf8Length(password) < kMinPasswordLength) return Error("too_short");
  {
    std::lock_guard<std::mutex> lock(mutex_);
    if (config_.has_credential) return Error("has_password");
  }
  Credential credential;
  if (!CreateCredential(password, &credential)) return Error("internal", "cannot hash");
  std::lock_guard<std::mutex> lock(mutex_);
  if (config_.has_credential) return Error("has_password");
  const GuardConfig previous = config_;
  config_.credential = std::move(credential);
  config_.has_credential = true;
  config_.failures = 0;
  config_.lock_remaining_ms = 0;
  lock_until_ = 0;
  std::string error;
  if (!ReadSettings(request, &error)) {
    config_ = previous;
    return Error("bad_request", error);
  }
  SaveConfig();
  ApplyWatcher(TrustRules(request), TrustProcesses(request));
  Log("password set up; guard %s with %zu apps", config_.enabled ? "on" : "off",
      config_.apps.size());
  return Ok().Set("token", NewToken(client));
}

Json GuardCore::OpConfigure(const Json& request, const ClientInfo& client) {
  std::lock_guard<std::mutex> lock(mutex_);
  if (!TokenValid(request["token"].AsString(), client)) return Error("auth");
  const GuardConfig previous = config_;
  std::string error;
  if (!ReadSettings(request, &error)) {
    config_ = previous;
    return Error("bad_request", error);
  }
  SaveConfig();
  ApplyWatcher(TrustRules(request), TrustProcesses(request));
  return Ok();
}

Json GuardCore::OpSetPassword(const Json& request, const ClientInfo& client) {
  const std::string& password = request["newPassword"].AsString();
  if (Utf8Length(password) < kMinPasswordLength) return Error("too_short");
  {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!TokenValid(request["token"].AsString(), client)) return Error("auth");
  }
  Credential credential;
  if (!CreateCredential(password, &credential)) return Error("internal", "cannot hash");
  std::lock_guard<std::mutex> lock(mutex_);
  config_.credential = std::move(credential);
  config_.has_credential = true;
  config_.failures = 0;
  config_.lock_remaining_ms = 0;
  lock_until_ = 0;
  SaveConfig();
  // Every other session typed the old password.
  const std::string keep = request["token"].AsString();
  tokens_.erase(std::remove_if(tokens_.begin(), tokens_.end(),
                               [&](const Token& t) { return t.value != keep; }),
                tokens_.end());
  Log("password changed");
  return Ok();
}

Json GuardCore::OpUnlock(const Json& request, const ClientInfo& client) {
  const int64_t hold_id = request["holdId"].AsInt();
  Pending asked;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    const Pending* found = FindPending(hold_id);
    if (!found) return Error("not_found");
    asked = *found;
  }
  Json reply;
  const Check check = CheckPassword(request["password"].AsString(), &reply);
  std::lock_guard<std::mutex> lock(mutex_);
  LogCheck(check, &asked, "prompt");
  if (check != Check::kOk) return reply;
  const Pending* hold = FindPending(hold_id);
  if (!hold || !watcher_->Release(hold_id)) return Error("not_found");
  const std::string rule = hold->rule_id;
  const DWORD session = hold->session;
  pending_.erase(std::remove_if(pending_.begin(), pending_.end(),
                                [&](const Pending& p) { return p.hold_id == hold_id; }),
                 pending_.end());
  unlocked_.insert(rule);
  StartUnlockLimit(rule);
  ClosePrompt(hold_id, client.pid);
  PresentNext(session);
  SaveState();
  Log("hold %lld unlocked", static_cast<long long>(hold_id));
  return Ok();
}

Json GuardCore::OpCancel(const Json& request) {
  const int64_t hold_id = request["holdId"].AsInt();
  std::lock_guard<std::mutex> lock(mutex_);
  const Pending* hold = FindPending(hold_id);
  if (!hold) return Error("not_found");
  Log("hold %lld cancelled", static_cast<long long>(hold_id));
  AddLog("cancelled", hold, "prompt");
  EndHold(hold_id, true);
  return Ok();
}

Json GuardCore::OpPrompt(const Json& request) {
  const int64_t hold_id = request["holdId"].AsInt();
  std::lock_guard<std::mutex> lock(mutex_);
  const Pending* hold = FindPending(hold_id);
  if (!hold) return Error("not_found");
  const Json* app = nullptr;
  for (const auto& candidate : config_.apps) {
    if (candidate["id"].AsString() == hold->rule_id) app = &candidate;
  }
  std::string name = app ? (*app)["name"].AsString() : std::string();
  if (name.empty()) name = WideToUtf8(hold->name);
  std::string path = WideToUtf8(hold->path);
  if (path.empty() && app) path = (*app)["path"].AsString();
  int64_t timeout = 0;
  for (const auto& [session, prompt] : prompts_) {
    if (prompt.hold_id == hold_id && prompt.deadline != 0) {
      const ULONGLONG now = Now();
      timeout = prompt.deadline > now ? static_cast<int64_t>((prompt.deadline - now) / 1000) : 0;
    }
  }
  Json reply = Ok()
                   .Set("holdId", Json(hold_id))
                   .Set("appName", name)
                   .Set("appPath", path)
                   .Set("relock", hold->relock)
                   .Set("timeoutSeconds", Json(timeout));
  if (app && (*app)["icon"].IsString()) reply.Set("icon", (*app)["icon"].AsString());
  LockoutInfo(&reply);
  return reply;
}

Json GuardCore::OpVerify(const Json& request) {
  Json reply;
  const Check check = CheckPassword(request["password"].AsString(), &reply);
  std::lock_guard<std::mutex> lock(mutex_);
  LogCheck(check, nullptr, "settings");
  return reply;
}

Json GuardCore::OpRelock(const Json& request, const ClientInfo& client) {
  std::lock_guard<std::mutex> lock(mutex_);
  if (!TokenValid(request["token"].AsString(), client)) return Error("auth");
  std::set<std::string> rules;
  for (const auto& id : request["ruleIds"].Items()) {
    if (!id.AsString().empty()) rules.insert(id.AsString());
  }
  return Ok().Set("count", watcher_->Relock(rules));
}

Json GuardCore::OpAuthorizeUninstall(const Json& request, const ClientInfo& client) {
  std::lock_guard<std::mutex> lock(mutex_);
  if (!TokenValid(request["token"].AsString(), client)) return Error("auth");
  uninstall_until_ = Now() + kUninstallWindowMs;
  Log("uninstall authorised for three minutes");
  return Ok();
}

Json GuardCore::OpUninstallStatus() {
  std::lock_guard<std::mutex> lock(mutex_);
  return Ok()
      .Set("authorized", uninstall_until_ > Now())
      .Set("hasPassword", config_.has_credential);
}

// ---- access log and phones (Phase 2C) ---------------------------------------

void GuardCore::NewChallenge(Pending* hold) {
  std::vector<uint8_t> bytes;
  if (!RandomBytes(32, &bytes)) {
    // No challenge, no phone answer; the password still works.
    hold->challenge.clear();
    hold->challenge_expires = 0;
    return;
  }
  hold->challenge = Base64UrlEncode(bytes);
  hold->challenge_expires = Now() + kChallengeLifetimeMs;
}

void GuardCore::RotateChallenges() {
  const ULONGLONG now = Now();
  for (auto& hold : pending_) {
    if (hold.previous_expires != 0 && now >= hold.previous_expires) {
      hold.previous_challenge.clear();
      hold.previous_expires = 0;
    }
    if (hold.challenge.empty() || hold.challenge_expires <= now + kChallengeRotateMs) {
      hold.previous_challenge = hold.challenge;
      hold.previous_expires = hold.challenge_expires;
      NewChallenge(&hold);
    }
  }
}

std::string GuardCore::AppNameFor(const std::string& rule_id, const std::wstring& fallback) const {
  for (const auto& app : config_.apps) {
    if (app["id"].AsString() == rule_id && !app["name"].AsString().empty()) {
      return app["name"].AsString();
    }
  }
  return WideToUtf8(fallback);
}

void GuardCore::AddLog(const char* kind, const Pending* hold, const char* source, int failures,
                       const std::string& by) {
  LogEntry entry;
  entry.seq = ++log_last_;
  entry.at_ms = WallNowMs();
  entry.kind = kind;
  entry.source = source;
  entry.failures = failures;
  entry.by = by;
  if (hold) {
    entry.app = AppNameFor(hold->rule_id, hold->name);
    entry.rule_id = hold->rule_id;
    entry.relock = hold->relock;
  }
  log_.push_back(std::move(entry));
  while (log_.size() > kMaxLog) log_.pop_front();
  store_.SaveLog(std::vector<LogEntry>(log_.begin(), log_.end()), log_last_);
}

void GuardCore::LogCheck(Check check, const Pending* hold, const char* source) {
  switch (check) {
    case Check::kOk:
      AddLog("unlocked", hold, source);
      break;
    case Check::kWrong:
      AddLog("wrong", hold, source, config_.failures);
      break;
    case Check::kLocked:
      AddLog("blocked", hold, source);
      break;
    case Check::kNoPassword:
      break;
  }
}

Json GuardCore::OpLog(const Json& request) {
  const int64_t after = request["after"].AsInt(0);
  int64_t limit = request["limit"].AsInt(100);
  if (limit < 1) limit = 1;
  if (limit > static_cast<int64_t>(kMaxLog)) limit = static_cast<int64_t>(kMaxLog);
  std::lock_guard<std::mutex> lock(mutex_);
  std::vector<const LogEntry*> found;
  for (const auto& entry : log_) {
    if (entry.seq > after) found.push_back(&entry);
  }
  // The newest |limit| of them, oldest first.
  const size_t skip = found.size() > static_cast<size_t>(limit) ? found.size() - limit : 0;
  Json entries = Json::Array();
  for (size_t i = skip; i < found.size(); ++i) entries.Push(GuardStore::LogEntryToJson(*found[i]));
  return Ok().Set("entries", entries).Set("last", Json(log_last_));
}

// A phone's signed answer to one frozen app. Refused unless the key is one
// the password owner trusted, the answer is in date, the challenge is one
// this hold still accepts, and the signature verifies. The signature is
// checked before anything is spent, so a forged answer cannot use up a real
// challenge; an accepted one ends the hold, and both of its challenges with
// it, so the same answer never works twice.
Json GuardCore::OpPhoneDecision(const Json& request) {
  const std::string& decision = request["decision"].AsString();
  const int64_t hold_id = request["holdId"].AsInt(-1);
  const std::string& challenge = request["challenge"].AsString();
  const int64_t expires = request["exp"].AsInt(0);
  const std::string& key_id = request["keyId"].AsString();
  std::vector<uint8_t> signature;
  if ((decision != "approve" && decision != "deny") || hold_id < 0 || challenge.empty() ||
      challenge.size() > 128 || key_id.size() != 16 ||
      !Base64UrlDecode(request["signature"].AsString(), &signature) || signature.size() != 64) {
    return Error("bad_request");
  }

  std::lock_guard<std::mutex> lock(mutex_);
  const Json* phone = nullptr;
  for (const auto& candidate : config_.phones) {
    if (candidate["keyId"].AsString() == key_id) phone = &candidate;
  }
  std::vector<uint8_t> public_key;
  if (!phone || !Base64UrlDecode((*phone)["signPublicKey"].AsString(), &public_key) ||
      PhoneKeyId(public_key) != key_id) {
    return Error("key");
  }
  const int64_t wall = WallNowMs();
  if (expires <= wall || expires > wall + kMaxDecisionLifetimeMs) return Error("expired");
  Pending* hold = nullptr;
  for (auto& candidate : pending_) {
    if (candidate.hold_id == hold_id) hold = &candidate;
  }
  if (!hold) return Error("not_found");
  const ULONGLONG now = Now();
  const bool live = (challenge == hold->challenge && now < hold->challenge_expires) ||
                    (!hold->previous_challenge.empty() && challenge == hold->previous_challenge &&
                     now < hold->previous_expires);
  if (!live) return Error("challenge");
  if (!VerifyP256(public_key,
                  PhoneDecisionText(decision, hold_id, challenge, expires, key_id), signature)) {
    Log("phone answer for hold %lld has a bad signature", static_cast<long long>(hold_id));
    return Error("signature");
  }
  // Spent from here on, whatever happens next.
  hold->challenge.clear();
  hold->challenge_expires = 0;
  hold->previous_challenge.clear();
  hold->previous_expires = 0;
  const std::string name = (*phone)["name"].AsString();
  const Pending asked = *hold;

  if (decision == "deny") {
    AddLog("phoneDenied", &asked, "phone", 0, name);
    Log("hold %lld ended from a phone", static_cast<long long>(hold_id));
    EndHold(hold_id, true);
    return Ok();
  }
  if (!watcher_ || !watcher_->Release(hold_id)) return Error("not_found");
  pending_.erase(std::remove_if(pending_.begin(), pending_.end(),
                                [&](const Pending& p) { return p.hold_id == hold_id; }),
                 pending_.end());
  unlocked_.insert(asked.rule_id);
  StartUnlockLimit(asked.rule_id);
  // The prompt on the screen has nothing left to ask.
  ClosePrompt(hold_id, 0);
  PresentNext(asked.session);
  SaveState();
  AddLog("phoneApproved", &asked, "phone", 0, name);
  Log("hold %lld unlocked from a phone", static_cast<long long>(hold_id));
  return Ok();
}

}  // namespace amc_guard_service
