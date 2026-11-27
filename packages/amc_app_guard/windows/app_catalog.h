#ifndef AMC_APP_GUARD_APP_CATALOG_H_
#define AMC_APP_GUARD_APP_CATALOG_H_

#include <windows.h>

#include <cstdint>
#include <string>
#include <vector>

namespace amc_guard {

struct AppInfo {
  std::wstring name;
  std::wstring path;
  std::wstring exe;
  std::wstring original;
  std::wstring product;
  std::vector<uint8_t> icon;
};

// Each call expects COM to be initialised on the calling thread.
std::vector<AppInfo> InstalledApps();
std::vector<AppInfo> RunningApps();
bool DescribeApp(const std::wstring& path, AppInfo* out, bool with_icon = true);

}  // namespace amc_guard

#endif  // AMC_APP_GUARD_APP_CATALOG_H_
