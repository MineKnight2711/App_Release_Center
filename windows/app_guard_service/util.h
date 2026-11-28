#ifndef AMC_APP_GUARD_SERVICE_UTIL_H_
#define AMC_APP_GUARD_SERVICE_UTIL_H_

#include <windows.h>

#include <cstdint>
#include <string>
#include <vector>

namespace amc_guard_service {

std::string Base64Encode(const std::vector<uint8_t>& bytes);
// Returns false on anything that is not padded standard base64.
bool Base64Decode(const std::string& text, std::vector<uint8_t>* bytes);

// Cryptographically random bytes (BCryptGenRandom).
bool RandomBytes(size_t count, std::vector<uint8_t>* bytes);
std::string HexEncode(const std::vector<uint8_t>& bytes);

// Constant-time comparison of two byte strings of the same length.
bool SameBytes(const std::vector<uint8_t>& a, const std::vector<uint8_t>& b);

bool ReadFileText(const std::wstring& path, std::string* text);
// Writes |path| through a temporary file and a rename, so a crash leaves the
// old file or the new one, never half of either.
bool WriteFileAtomic(const std::wstring& path, const std::string& text);

std::wstring JoinPath(const std::wstring& directory, const std::wstring& name);
std::wstring DirectoryOf(const std::wstring& path);
std::wstring FileNameOf(const std::wstring& path);
std::wstring ExecutablePath();

// Wall clock in Unix milliseconds, for showing a lockout end to people.
int64_t WallNowMs();

// Where log lines go: stdout in console mode, a capped file for the service.
void SetLogFile(const std::wstring& path);
void Log(const char* format, ...);

}  // namespace amc_guard_service

#endif  // AMC_APP_GUARD_SERVICE_UTIL_H_
