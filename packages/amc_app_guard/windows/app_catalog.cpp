#include "app_catalog.h"

#include <dwmapi.h>
#include <objidl.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <wincodec.h>

#include <filesystem>
#include <map>
#include <set>

#include "process_watcher.h"

namespace amc_guard {
namespace {

template <typename T>
void SafeRelease(T** pointer) {
  if (*pointer) {
    (*pointer)->Release();
    *pointer = nullptr;
  }
}

std::vector<uint8_t> PngFromIcon(HICON icon) {
  std::vector<uint8_t> png;
  IWICImagingFactory* factory = nullptr;
  IWICBitmap* bitmap = nullptr;
  IStream* stream = nullptr;
  IWICBitmapEncoder* encoder = nullptr;
  IWICBitmapFrameEncode* frame = nullptr;
  IPropertyBag2* properties = nullptr;
  UINT width = 0, height = 0;
  WICPixelFormatGUID format = GUID_WICPixelFormat32bppBGRA;
  bool ok = SUCCEEDED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                                       IID_PPV_ARGS(&factory))) &&
            SUCCEEDED(factory->CreateBitmapFromHICON(icon, &bitmap)) &&
            SUCCEEDED(bitmap->GetSize(&width, &height)) &&
            SUCCEEDED(CreateStreamOnHGlobal(nullptr, TRUE, &stream)) &&
            SUCCEEDED(factory->CreateEncoder(GUID_ContainerFormatPng, nullptr, &encoder)) &&
            SUCCEEDED(encoder->Initialize(stream, WICBitmapEncoderNoCache)) &&
            SUCCEEDED(encoder->CreateNewFrame(&frame, &properties)) &&
            SUCCEEDED(frame->Initialize(properties)) &&
            SUCCEEDED(frame->SetSize(width, height)) &&
            SUCCEEDED(frame->SetPixelFormat(&format)) &&
            SUCCEEDED(frame->WriteSource(bitmap, nullptr)) && SUCCEEDED(frame->Commit()) &&
            SUCCEEDED(encoder->Commit());
  if (ok) {
    STATSTG stat{};
    HGLOBAL global = nullptr;
    if (SUCCEEDED(stream->Stat(&stat, STATFLAG_NONAME)) &&
        SUCCEEDED(GetHGlobalFromStream(stream, &global))) {
      const auto size = static_cast<size_t>(stat.cbSize.QuadPart);
      if (const void* data = GlobalLock(global)) {
        const auto* bytes = static_cast<const uint8_t*>(data);
        png.assign(bytes, bytes + size);
        GlobalUnlock(global);
      }
    }
  }
  SafeRelease(&properties);
  SafeRelease(&frame);
  SafeRelease(&encoder);
  SafeRelease(&stream);
  SafeRelease(&bitmap);
  SafeRelease(&factory);
  return png;
}

std::vector<uint8_t> IconPng(const std::wstring& path) {
  HICON large = nullptr;
  if (FAILED(SHDefExtractIconW(path.c_str(), 0, 0, &large, nullptr, MAKELONG(48, 16))) ||
      !large) {
    SHFILEINFOW info{};
    if (SHGetFileInfoW(path.c_str(), 0, &info, sizeof(info), SHGFI_ICON | SHGFI_LARGEICON)) {
      large = info.hIcon;
    }
  }
  if (!large) return {};
  auto png = PngFromIcon(large);
  DestroyIcon(large);
  return png;
}

std::wstring Stem(const std::wstring& path) {
  std::wstring name = std::filesystem::path(path).filename().wstring();
  const size_t dot = name.find_last_of(L'.');
  return dot == std::wstring::npos ? name : name.substr(0, dot);
}

std::wstring KnownFolder(REFKNOWNFOLDERID id) {
  PWSTR raw = nullptr;
  std::wstring path;
  if (SUCCEEDED(SHGetKnownFolderPath(id, 0, nullptr, &raw)) && raw) path = raw;
  CoTaskMemFree(raw);
  return path;
}

std::wstring ShortcutTarget(const std::wstring& link) {
  IShellLinkW* shell_link = nullptr;
  IPersistFile* file = nullptr;
  std::wstring target;
  if (SUCCEEDED(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER,
                                 IID_PPV_ARGS(&shell_link))) &&
      SUCCEEDED(shell_link->QueryInterface(IID_PPV_ARGS(&file))) &&
      SUCCEEDED(file->Load(link.c_str(), STGM_READ))) {
    wchar_t path[MAX_PATH] = {};
    if (SUCCEEDED(shell_link->GetPath(path, MAX_PATH, nullptr, 0))) {
      wchar_t expanded[MAX_PATH] = {};
      const DWORD length = ExpandEnvironmentStringsW(path, expanded, MAX_PATH);
      target = length > 0 && length <= MAX_PATH ? expanded : path;
    }
  }
  SafeRelease(&file);
  SafeRelease(&shell_link);
  return target;
}

bool LooksLikeUninstaller(const std::wstring& lower) {
  for (const wchar_t* word : {L"uninstall", L"unins0", L"uninst", L"g\x1ee1 c\x00e0i", L"remove "}) {
    if (lower.find(word) != std::wstring::npos) return true;
  }
  return false;
}

std::wstring SelfPath() {
  return Lower(ProcessPath(GetCurrentProcess()));
}

}  // namespace

bool DescribeApp(const std::wstring& path, AppInfo* out, bool with_icon) {
  std::error_code error;
  if (path.empty() || !std::filesystem::is_regular_file(path, error)) return false;
  const std::wstring exe = Lower(std::filesystem::path(path).filename().wstring());
  if (exe.size() < 5 || exe.substr(exe.size() - 4) != L".exe") return false;
  AppInfo info;
  info.path = path;
  info.exe = exe;
  std::wstring description;
  ReadVersionStrings(path, &info.original, &info.product, &description);
  info.name = !description.empty() ? description : Stem(path);
  if (with_icon) info.icon = IconPng(path);
  *out = std::move(info);
  return true;
}

std::vector<AppInfo> InstalledApps() {
  const std::wstring self = SelfPath();
  std::map<std::wstring, AppInfo> apps;
  for (const auto& root : {KnownFolder(FOLDERID_CommonPrograms), KnownFolder(FOLDERID_Programs)}) {
    if (root.empty()) continue;
    std::error_code error;
    std::filesystem::recursive_directory_iterator it(
        root, std::filesystem::directory_options::skip_permission_denied, error);
    for (; !error && it != std::filesystem::recursive_directory_iterator(); it.increment(error)) {
      if (it.depth() > 4) {
        it.disable_recursion_pending();
        continue;
      }
      const auto& entry = *it;
      if (!entry.is_regular_file(error)) continue;
      const std::wstring link = entry.path().wstring();
      if (Lower(entry.path().extension().wstring()) != L".lnk") continue;
      const std::wstring display = Stem(link);
      if (LooksLikeUninstaller(Lower(display))) continue;
      const std::wstring target = ShortcutTarget(link);
      const std::wstring key = Lower(target);
      if (target.empty() || key == self || LooksLikeUninstaller(key) || apps.count(key)) continue;
      AppInfo info;
      if (!DescribeApp(target, &info, false)) continue;
      if (IsProtectedSystemName(info.exe)) continue;
      info.name = display;
      apps[key] = std::move(info);
    }
  }
  std::vector<AppInfo> result;
  result.reserve(apps.size());
  for (auto& [key, info] : apps) {
    info.icon = IconPng(info.path);
    result.push_back(std::move(info));
  }
  return result;
}

namespace {
struct WindowScan {
  std::set<DWORD> pids;
};

BOOL CALLBACK CollectWindow(HWND window, LPARAM param) {
  auto* scan = reinterpret_cast<WindowScan*>(param);
  if (!IsWindowVisible(window) || GetWindow(window, GW_OWNER)) return TRUE;
  if (GetWindowLongPtrW(window, GWL_EXSTYLE) & WS_EX_TOOLWINDOW) return TRUE;
  if (GetWindowTextLengthW(window) == 0) return TRUE;
  DWORD cloaked = 0;
  if (SUCCEEDED(DwmGetWindowAttribute(window, DWMWA_CLOAKED, &cloaked, sizeof(cloaked))) &&
      cloaked) {
    return TRUE;
  }
  DWORD pid = 0;
  GetWindowThreadProcessId(window, &pid);
  if (pid != 0 && pid != GetCurrentProcessId()) scan->pids.insert(pid);
  return TRUE;
}
}  // namespace

std::vector<AppInfo> RunningApps() {
  WindowScan scan;
  EnumWindows(CollectWindow, reinterpret_cast<LPARAM>(&scan));
  const std::wstring self = SelfPath();
  std::map<std::wstring, AppInfo> apps;
  for (const DWORD pid : scan.pids) {
    HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (!process) continue;
    const std::wstring path = ProcessPath(process);
    CloseHandle(process);
    const std::wstring key = Lower(path);
    if (path.empty() || key == self || apps.count(key)) continue;
    AppInfo info;
    if (!DescribeApp(path, &info)) continue;
    if (IsProtectedSystemName(info.exe)) continue;
    apps[key] = std::move(info);
  }
  std::vector<AppInfo> result;
  for (auto& [key, info] : apps) result.push_back(std::move(info));
  return result;
}

}  // namespace amc_guard
