#include "guard_store.h"

#include <aclapi.h>
#include <sddl.h>
#include <shlobj.h>

#include "util.h"

namespace amc_guard_service {
namespace {

// Protected DACL: SYSTEM and Administrators, full control, inherited by
// every file. Owner Administrators, so a folder a user created first is
// taken back.
constexpr wchar_t kDirectorySddl[] = L"O:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)";

bool ApplyProtection(const std::wstring& directory, std::string* error) {
  PSECURITY_DESCRIPTOR descriptor = nullptr;
  if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(kDirectorySddl, SDDL_REVISION_1,
                                                            &descriptor, nullptr)) {
    *error = "cannot build the data directory ACL";
    return false;
  }
  BOOL present = FALSE, defaulted = FALSE;
  PACL dacl = nullptr;
  PSID owner = nullptr;
  GetSecurityDescriptorDacl(descriptor, &present, &dacl, &defaulted);
  GetSecurityDescriptorOwner(descriptor, &owner, &defaulted);
  std::wstring path = directory;
  const DWORD result = SetNamedSecurityInfoW(
      path.data(), SE_FILE_OBJECT,
      OWNER_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION |
          PROTECTED_DACL_SECURITY_INFORMATION,
      owner, nullptr, dacl, nullptr);
  LocalFree(descriptor);
  if (result != ERROR_SUCCESS) {
    *error = "cannot set the data directory ACL (error " + std::to_string(result) + ")";
    return false;
  }
  return true;
}

bool CreateDirectoryTree(const std::wstring& path) {
  if (path.empty()) return false;
  const DWORD attributes = GetFileAttributesW(path.c_str());
  if (attributes != INVALID_FILE_ATTRIBUTES) return (attributes & FILE_ATTRIBUTE_DIRECTORY) != 0;
  const std::wstring parent = DirectoryOf(path);
  if (!parent.empty() && parent != path && !CreateDirectoryTree(parent)) return false;
  return CreateDirectoryW(path.c_str(), nullptr) || GetLastError() == ERROR_ALREADY_EXISTS;
}

Json KeyToJson(const amc_guard::ProcessKey& key) {
  return Json::Object()
      .Set("pid", Json(static_cast<int64_t>(key.pid)))
      .Set("created", Json(static_cast<int64_t>(key.created)));
}

bool KeyFromJson(const Json& json, amc_guard::ProcessKey* key) {
  if (!json["pid"].IsNumber() || !json["created"].IsNumber()) return false;
  key->pid = static_cast<DWORD>(json["pid"].AsInt());
  key->created = static_cast<ULONGLONG>(json["created"].AsInt());
  return key->pid != 0;
}

}  // namespace

std::wstring DefaultServiceDataDirectory() {
  PWSTR program_data = nullptr;
  std::wstring path;
  if (SUCCEEDED(SHGetKnownFolderPath(FOLDERID_ProgramData, 0, nullptr, &program_data))) {
    path = JoinPath(program_data, L"App Management Center\\App Guard");
  }
  CoTaskMemFree(program_data);
  return path;
}

GuardStore::GuardStore(std::wstring directory, bool protect)
    : directory_(std::move(directory)), protect_(protect) {}

GuardStore::~GuardStore() {
  if (lock_ != INVALID_HANDLE_VALUE) CloseHandle(lock_);
}

bool GuardStore::Prepare(std::string* error) {
  if (!CreateDirectoryTree(directory_)) {
    *error = "cannot create the data directory";
    return false;
  }
  if (protect_ && !ApplyProtection(directory_, error)) return false;
  if (lock_ == INVALID_HANDLE_VALUE) {
    lock_ = CreateFileW(directory_.c_str(), FILE_LIST_DIRECTORY,
                        FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_EXISTING,
                        FILE_FLAG_BACKUP_SEMANTICS, nullptr);
  }
  return true;
}

Json GuardStore::CredentialToJson(const Credential& credential) {
  return Json::Object()
      .Set("salt", Base64Encode(credential.salt))
      .Set("hash", Base64Encode(credential.hash))
      .Set("kdf", Json::Object()
                      .Set("algorithm", "argon2id")
                      .Set("memoryKiB", Json(credential.params.memory_kib))
                      .Set("iterations", Json(credential.params.iterations))
                      .Set("parallelism", Json(credential.params.parallelism)));
}

bool GuardStore::CredentialFromJson(const Json& json, Credential* credential) {
  if (!json.IsObject()) return false;
  const Json& kdf = json["kdf"];
  if (kdf["algorithm"].AsString() != "argon2id") return false;
  Credential parsed;
  if (!Base64Decode(json["salt"].AsString(), &parsed.salt) ||
      !Base64Decode(json["hash"].AsString(), &parsed.hash)) {
    return false;
  }
  if (parsed.salt.size() < 16 || parsed.hash.size() != 32) return false;
  parsed.params.memory_kib = static_cast<uint32_t>(kdf["memoryKiB"].AsInt(-1));
  parsed.params.iterations = static_cast<uint32_t>(kdf["iterations"].AsInt(-1));
  parsed.params.parallelism = static_cast<uint32_t>(kdf["parallelism"].AsInt(-1));
  *credential = std::move(parsed);
  return true;
}

bool GuardStore::LoadConfig(GuardConfig* config) {
  *config = GuardConfig();
  std::string text;
  if (!ReadFileText(JoinPath(directory_, L"config.json"), &text)) return false;
  Json json;
  if (!Json::Parse(text, &json) || !json.IsObject()) {
    Log("config.json is damaged; starting from defaults");
    return false;
  }
  config->enabled = json["enabled"].AsBool();
  for (const auto& app : json["apps"].Items()) {
    if (app.IsObject() && !app["id"].AsString().empty()) config->apps.push_back(app);
  }
  config->has_credential = CredentialFromJson(json["credential"], &config->credential);
  config->failures = static_cast<int>(json["failures"].AsInt());
  if (config->failures < 0) config->failures = 0;
  config->lock_remaining_ms = json["lockRemainingMs"].AsInt();
  if (config->lock_remaining_ms < 0) config->lock_remaining_ms = 0;
  config->relock_on_screen_lock = json["relockOnScreenLock"].AsBool();
  const int limit = static_cast<int>(json["maxUnlockMinutes"].AsInt());
  config->max_unlock_minutes =
      (limit == 15 || limit == 30 || limit == 60 || limit == 120) ? limit : 0;
  for (const auto& phone : json["phones"].Items()) {
    if (phone.IsObject() && !phone["keyId"].AsString().empty()) config->phones.push_back(phone);
  }
  const std::string& mode = json["alertMode"].AsString();
  config->alert_mode = (mode == "off" || mode == "every") ? mode : "failures";
  const int after = static_cast<int>(json["alertAfter"].AsInt(3));
  config->alert_after = (after >= 1 && after <= 20) ? after : 3;
  return true;
}

bool GuardStore::SaveConfig(const GuardConfig& config) {
  Json apps = Json::Array();
  for (const auto& app : config.apps) apps.Push(app);
  Json json = Json::Object()
                  .Set("version", 1)
                  .Set("enabled", config.enabled)
                  .Set("apps", apps)
                  .Set("failures", config.failures)
                  .Set("lockRemainingMs", Json(config.lock_remaining_ms))
                  .Set("relockOnScreenLock", config.relock_on_screen_lock)
                  .Set("maxUnlockMinutes", config.max_unlock_minutes);
  Json phones = Json::Array();
  for (const auto& phone : config.phones) phones.Push(phone);
  json.Set("phones", phones)
      .Set("alertMode", config.alert_mode)
      .Set("alertAfter", config.alert_after);
  if (config.has_credential) json.Set("credential", CredentialToJson(config.credential));
  const bool ok = WriteFileAtomic(JoinPath(directory_, L"config.json"), json.Dump());
  if (!ok) Log("cannot write config.json (error %lu)", GetLastError());
  return ok;
}

bool GuardStore::LoadState(GuardState* state) {
  *state = GuardState();
  std::string text;
  if (!ReadFileText(JoinPath(directory_, L"state.json"), &text)) return false;
  Json json;
  if (!Json::Parse(text, &json)) return false;
  for (const auto& item : json["holds"].Items()) {
    amc_guard::ProcessKey key;
    if (KeyFromJson(item, &key)) state->holds.push_back(key);
  }
  for (const auto& item : json["allowed"].Items()) {
    AllowedProcess allowed;
    if (KeyFromJson(item, &allowed.key)) {
      allowed.rule_id = item["ruleId"].AsString();
      state->allowed.push_back(allowed);
    }
  }
  return true;
}

bool GuardStore::SaveState(const GuardState& state) {
  Json holds = Json::Array();
  for (const auto& key : state.holds) holds.Push(KeyToJson(key));
  Json allowed = Json::Array();
  for (const auto& entry : state.allowed) {
    allowed.Push(KeyToJson(entry.key).Set("ruleId", entry.rule_id));
  }
  const Json json = Json::Object().Set("holds", holds).Set("allowed", allowed);
  return WriteFileAtomic(JoinPath(directory_, L"state.json"), json.Dump());
}

Json GuardStore::LogEntryToJson(const LogEntry& entry) {
  Json json = Json::Object()
                  .Set("seq", Json(entry.seq))
                  .Set("at", Json(entry.at_ms))
                  .Set("kind", entry.kind);
  if (!entry.app.empty()) json.Set("app", entry.app);
  if (!entry.rule_id.empty()) json.Set("ruleId", entry.rule_id);
  if (entry.failures > 0) json.Set("failures", entry.failures);
  if (!entry.by.empty()) json.Set("by", entry.by);
  if (entry.relock) json.Set("relock", true);
  if (entry.source != "prompt") json.Set("source", entry.source);
  return json;
}

bool GuardStore::LoadLog(std::vector<LogEntry>* entries, int64_t* last) {
  entries->clear();
  *last = 0;
  std::string text;
  if (!ReadFileText(JoinPath(directory_, L"log.json"), &text)) return false;
  Json json;
  if (!Json::Parse(text, &json) || !json.IsObject()) {
    Log("log.json is damaged; starting a new log");
    return false;
  }
  for (const auto& item : json["entries"].Items()) {
    LogEntry entry;
    entry.seq = item["seq"].AsInt();
    entry.at_ms = item["at"].AsInt();
    entry.kind = item["kind"].AsString();
    if (entry.seq <= 0 || entry.kind.empty()) continue;
    entry.app = item["app"].AsString();
    entry.rule_id = item["ruleId"].AsString();
    entry.failures = static_cast<int>(item["failures"].AsInt());
    entry.by = item["by"].AsString();
    entry.relock = item["relock"].AsBool();
    entry.source = item["source"].AsString().empty() ? "prompt" : item["source"].AsString();
    if (entry.seq > *last) *last = entry.seq;
    entries->push_back(std::move(entry));
  }
  if (json["last"].AsInt() > *last) *last = json["last"].AsInt();
  return true;
}

bool GuardStore::SaveLog(const std::vector<LogEntry>& entries, int64_t last) {
  Json items = Json::Array();
  for (const auto& entry : entries) items.Push(LogEntryToJson(entry));
  const Json json = Json::Object().Set("version", 1).Set("last", Json(last)).Set("entries", items);
  const bool ok = WriteFileAtomic(JoinPath(directory_, L"log.json"), json.Dump());
  if (!ok) Log("cannot write log.json (error %lu)", GetLastError());
  return ok;
}

std::wstring GuardStore::InstalledAmcPath() {
  std::string text;
  if (!ReadFileText(JoinPath(directory_, L"service.json"), &text)) return {};
  // PowerShell may write a byte order mark.
  if (text.size() >= 3 && static_cast<unsigned char>(text[0]) == 0xEF &&
      static_cast<unsigned char>(text[1]) == 0xBB && static_cast<unsigned char>(text[2]) == 0xBF) {
    text.erase(0, 3);
  }
  Json json;
  if (!Json::Parse(text, &json)) return {};
  return amc_guard::Utf8ToWide(json["amcPath"].AsString());
}

}  // namespace amc_guard_service
