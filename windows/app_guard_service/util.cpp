#include "util.h"

#include <bcrypt.h>

#include <cstdarg>
#include <cstdio>
#include <mutex>

namespace amc_guard_service {
namespace {

constexpr char kAlphabet[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
constexpr LONGLONG kMaxLogBytes = 512 * 1024;

std::mutex g_log_mutex;
std::wstring g_log_file;

int DecodeChar(char c) {
  if (c >= 'A' && c <= 'Z') return c - 'A';
  if (c >= 'a' && c <= 'z') return c - 'a' + 26;
  if (c >= '0' && c <= '9') return c - '0' + 52;
  if (c == '+') return 62;
  if (c == '/') return 63;
  return -1;
}

}  // namespace

std::string Base64Encode(const std::vector<uint8_t>& bytes) {
  std::string out;
  out.reserve((bytes.size() + 2) / 3 * 4);
  size_t i = 0;
  for (; i + 2 < bytes.size(); i += 3) {
    const uint32_t n = (bytes[i] << 16) | (bytes[i + 1] << 8) | bytes[i + 2];
    out.push_back(kAlphabet[(n >> 18) & 63]);
    out.push_back(kAlphabet[(n >> 12) & 63]);
    out.push_back(kAlphabet[(n >> 6) & 63]);
    out.push_back(kAlphabet[n & 63]);
  }
  if (i + 1 == bytes.size()) {
    const uint32_t n = bytes[i] << 16;
    out.push_back(kAlphabet[(n >> 18) & 63]);
    out.push_back(kAlphabet[(n >> 12) & 63]);
    out.append("==");
  } else if (i + 2 == bytes.size()) {
    const uint32_t n = (bytes[i] << 16) | (bytes[i + 1] << 8);
    out.push_back(kAlphabet[(n >> 18) & 63]);
    out.push_back(kAlphabet[(n >> 12) & 63]);
    out.push_back(kAlphabet[(n >> 6) & 63]);
    out.push_back('=');
  }
  return out;
}

bool Base64Decode(const std::string& text, std::vector<uint8_t>* bytes) {
  bytes->clear();
  if (text.size() % 4 != 0) return false;
  for (size_t i = 0; i < text.size(); i += 4) {
    int values[4];
    int padding = 0;
    for (int j = 0; j < 4; ++j) {
      const char c = text[i + j];
      if (c == '=') {
        // Padding only at the very end, and at most two.
        if (i + 4 != text.size() || j < 2) return false;
        values[j] = 0;
        ++padding;
      } else {
        if (padding) return false;
        values[j] = DecodeChar(c);
        if (values[j] < 0) return false;
      }
    }
    const uint32_t n = (values[0] << 18) | (values[1] << 12) | (values[2] << 6) | values[3];
    bytes->push_back(static_cast<uint8_t>(n >> 16));
    if (padding < 2) bytes->push_back(static_cast<uint8_t>(n >> 8));
    if (padding < 1) bytes->push_back(static_cast<uint8_t>(n));
  }
  return true;
}

bool RandomBytes(size_t count, std::vector<uint8_t>* bytes) {
  bytes->assign(count, 0);
  return BCryptGenRandom(nullptr, bytes->data(), static_cast<ULONG>(count),
                         BCRYPT_USE_SYSTEM_PREFERRED_RNG) == 0;
}

std::string HexEncode(const std::vector<uint8_t>& bytes) {
  static const char kHex[] = "0123456789abcdef";
  std::string out;
  for (const uint8_t b : bytes) {
    out.push_back(kHex[b >> 4]);
    out.push_back(kHex[b & 15]);
  }
  return out;
}

bool SameBytes(const std::vector<uint8_t>& a, const std::vector<uint8_t>& b) {
  if (a.size() != b.size()) return false;
  uint8_t difference = 0;
  for (size_t i = 0; i < a.size(); ++i) difference |= static_cast<uint8_t>(a[i] ^ b[i]);
  return difference == 0;
}

bool ReadFileText(const std::wstring& path, std::string* text) {
  text->clear();
  HANDLE file = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING,
                            FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return false;
  LARGE_INTEGER size{};
  bool ok = GetFileSizeEx(file, &size) && size.QuadPart < (64 << 20);
  if (ok) {
    text->resize(static_cast<size_t>(size.QuadPart));
    DWORD read = 0;
    ok = size.QuadPart == 0 ||
         (ReadFile(file, text->data(), static_cast<DWORD>(size.QuadPart), &read, nullptr) &&
          read == size.QuadPart);
  }
  CloseHandle(file);
  if (!ok) text->clear();
  return ok;
}

bool WriteFileAtomic(const std::wstring& path, const std::string& text) {
  const std::wstring temp = path + L".tmp";
  HANDLE file = CreateFileW(temp.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS,
                            FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return false;
  DWORD written = 0;
  bool ok = text.empty() ||
            (WriteFile(file, text.data(), static_cast<DWORD>(text.size()), &written, nullptr) &&
             written == text.size());
  ok = ok && FlushFileBuffers(file);
  CloseHandle(file);
  if (ok) {
    ok = MoveFileExW(temp.c_str(), path.c_str(),
                     MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH) != FALSE;
  }
  if (!ok) DeleteFileW(temp.c_str());
  return ok;
}

std::wstring JoinPath(const std::wstring& directory, const std::wstring& name) {
  if (directory.empty()) return name;
  const wchar_t last = directory.back();
  return (last == L'\\' || last == L'/') ? directory + name : directory + L"\\" + name;
}

std::wstring DirectoryOf(const std::wstring& path) {
  const size_t slash = path.find_last_of(L"\\/");
  return slash == std::wstring::npos ? std::wstring() : path.substr(0, slash);
}

std::wstring FileNameOf(const std::wstring& path) {
  const size_t slash = path.find_last_of(L"\\/");
  return slash == std::wstring::npos ? path : path.substr(slash + 1);
}

std::wstring ExecutablePath() {
  std::wstring path(32768, L'\0');
  const DWORD length = GetModuleFileNameW(nullptr, path.data(), static_cast<DWORD>(path.size()));
  if (length == 0 || length >= path.size()) return {};
  path.resize(length);
  return path;
}

int64_t WallNowMs() {
  FILETIME now{};
  GetSystemTimeAsFileTime(&now);
  const int64_t ticks = (static_cast<int64_t>(now.dwHighDateTime) << 32) | now.dwLowDateTime;
  // FILETIME counts 100 ns from 1601; Unix time starts 11644473600 s later.
  return ticks / 10000 - 11644473600000LL;
}

void SetLogFile(const std::wstring& path) {
  std::lock_guard<std::mutex> lock(g_log_mutex);
  g_log_file = path;
}

void Log(const char* format, ...) {
  char message[2048];
  va_list args;
  va_start(args, format);
  vsnprintf(message, sizeof(message), format, args);
  va_end(args);

  SYSTEMTIME now{};
  GetLocalTime(&now);
  char line[2200];
  snprintf(line, sizeof(line), "%04u-%02u-%02u %02u:%02u:%02u.%03u %s\r\n", now.wYear,
           now.wMonth, now.wDay, now.wHour, now.wMinute, now.wSecond, now.wMilliseconds,
           message);

  std::lock_guard<std::mutex> lock(g_log_mutex);
  if (g_log_file.empty()) {
    fputs(line, stdout);
    fflush(stdout);
    return;
  }
  WIN32_FILE_ATTRIBUTE_DATA info{};
  if (GetFileAttributesExW(g_log_file.c_str(), GetFileExInfoStandard, &info)) {
    const LONGLONG size =
        (static_cast<LONGLONG>(info.nFileSizeHigh) << 32) | info.nFileSizeLow;
    if (size > kMaxLogBytes) {
      MoveFileExW(g_log_file.c_str(), (g_log_file + L".old").c_str(), MOVEFILE_REPLACE_EXISTING);
    }
  }
  HANDLE file = CreateFileW(g_log_file.c_str(), FILE_APPEND_DATA, FILE_SHARE_READ, nullptr,
                            OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return;
  DWORD written = 0;
  WriteFile(file, line, static_cast<DWORD>(strlen(line)), &written, nullptr);
  CloseHandle(file);
}

}  // namespace amc_guard_service
