#include "camera_channel.h"

#include <bcrypt.h>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>
#include <shlobj.h>

#include <array>
#include <atomic>
#include <cstring>
#include <string>
#include <thread>
#include <vector>

namespace {

using Value = flutter::EncodableValue;
using Result = flutter::MethodResult<Value>;
using Handle = std::unique_ptr<void, decltype(&CloseHandle)>;

constexpr wchar_t kUninstallKey[] =
    L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\"
    L"EasyLinkLabs.EasyLinkCamera_is1";
constexpr wchar_t kClassKey[] =
    L"SOFTWARE\\Classes\\CLSID\\{EDB2BB1A-6B42-4EAB-9F85-2A89C8B2E38F}";
constexpr wchar_t kControl[] = L"\\EasyLinkCameraControl.exe";
constexpr wchar_t kSource[] = L"\\EasyLinkCameraSource.dll";
constexpr wchar_t kUninstaller[] = L"\\unins000.exe";
constexpr wchar_t kUninstallerData[] = L"\\unins000.dat";
constexpr char kDigest[] = EASYLINK_CAMERA_SETUP_SHA256;
constexpr bool kSetupIncluded = sizeof(kDigest) == 65;

bool Supported() {
  // An x64 app can also run under emulation on Windows on Arm. Ask for the
  // native machine, without adding a loader requirement on older Windows.
  using QueryMachine = BOOL(WINAPI*)(HANDLE, USHORT*, USHORT*);
  const auto address = GetProcAddress(GetModuleHandleW(L"kernel32.dll"),
                                      "IsWow64Process2");
  if (!address) return false;
  QueryMachine machine = nullptr;
  static_assert(sizeof(machine) == sizeof(address));
  std::memcpy(&machine, &address, sizeof(machine));
  USHORT process = 0;
  USHORT native = 0;
  if (!machine(GetCurrentProcess(), &process, &native) ||
      native != IMAGE_FILE_MACHINE_AMD64 || process != IMAGE_FILE_MACHINE_UNKNOWN) {
    return false;
  }
  OSVERSIONINFOEXW version{};
  version.dwOSVersionInfoSize = sizeof(version);
  version.dwBuildNumber = 22000;
  version.wProductType = VER_NT_WORKSTATION;
  DWORDLONG mask = VerSetConditionMask(0, VER_BUILDNUMBER, VER_GREATER_EQUAL);
  mask = VerSetConditionMask(mask, VER_PRODUCT_TYPE, VER_EQUAL);
  return VerifyVersionInfoW(&version, VER_BUILDNUMBER | VER_PRODUCT_TYPE, mask) != FALSE;
}

std::wstring ComponentDirectory() {
  PWSTR programs = nullptr;
  const auto hr = SHGetKnownFolderPath(FOLDERID_ProgramFilesX64,
                                       KF_FLAG_DEFAULT, nullptr, &programs);
  std::wstring path;
  if (SUCCEEDED(hr)) {
    path = std::wstring(programs) + L"\\EasyLink\\Camera";
  }
  CoTaskMemFree(programs);
  return path;
}

std::wstring SetupPath() {
  std::wstring path(32768, L'\0');
  const auto length = GetModuleFileNameW(nullptr, path.data(),
                                         static_cast<DWORD>(path.size()));
  if (!length || length >= path.size()) return {};
  path.resize(length);
  return path.substr(0, path.rfind(L'\\') + 1) + L"EasyLinkCameraSetup.exe";
}

std::string Utf8(const std::wstring& path) {
  const int length = static_cast<int>(path.size());
  const int size = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, path.data(),
                                       length, nullptr, 0, nullptr, nullptr);
  if (size <= 0) return {};
  std::string result(size, '\0');
  if (!WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, path.data(), length,
                           result.data(), size, nullptr, nullptr)) return {};
  return result;
}

bool SamePath(const std::wstring& a, const std::wstring& b) {
  return CompareStringOrdinal(a.c_str(), -1, b.c_str(), -1, TRUE) == CSTR_EQUAL;
}

// Registry values are evidence only. No command, argument or executable path
// is ever sourced from a registration or from a Dart method argument.
bool RegistrationMatches(const wchar_t* key, const wchar_t* name,
                         const std::wstring& expected, bool directory = false) {
  std::wstring value(32768, L'\0');
  DWORD bytes = static_cast<DWORD>(value.size() * sizeof(wchar_t));
  if (RegGetValueW(HKEY_LOCAL_MACHINE, key, name,
                   RRF_RT_REG_SZ | RRF_SUBKEY_WOW6464KEY | RRF_NOEXPAND, nullptr,
                   value.data(), &bytes) != ERROR_SUCCESS ||
      bytes != (wcslen(value.c_str()) + 1) * sizeof(wchar_t)) return false;
  value.resize(wcslen(value.c_str()));
  if (directory && !value.empty() && value.back() == L'\\') {
    value.pop_back();
  }
  return SamePath(value, expected);
}

// Keep directory handles open without delete sharing, so a parent cannot be
// renamed out from under the checked path. Reject links and redirected paths.
// The file handle additionally denies writers for the entire verification.
class LockedFile {
 public:
  bool Open(const std::wstring& path) {
    if (path.size() < 4 || path[1] != L':' || path[2] != L'\\' ||
        GetDriveTypeW(path.substr(0, 3).c_str()) != DRIVE_FIXED) return false;
    for (auto end = path.find(L'\\', 3); end != std::wstring::npos;
         end = path.find(L'\\', end + 1)) {
      if (!Lock(path.substr(0, end), true)) return false;
    }
    if (!Lock(path, false)) return false;
    std::wstring final_name(32768, L'\0');
    const DWORD count = GetFinalPathNameByHandleW(
        file(), final_name.data(), static_cast<DWORD>(final_name.size()),
        FILE_NAME_NORMALIZED | VOLUME_NAME_DOS);
    if (!count || count >= final_name.size()) return false;
    final_name.resize(count);
    return SamePath(final_name, L"\\\\?\\" + path);
  }

  HANDLE file() const { return locks_.back().get(); }
  void Release() { locks_.clear(); }

 private:
  bool Lock(const std::wstring& path, bool directory) {
    const HANDLE raw = CreateFileW(
        path.c_str(), directory ? FILE_LIST_DIRECTORY | FILE_READ_ATTRIBUTES
                                : GENERIC_READ,
        directory ? FILE_SHARE_READ | FILE_SHARE_WRITE : FILE_SHARE_READ,
        nullptr, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT |
        (directory ? FILE_FLAG_BACKUP_SEMANTICS : FILE_FLAG_SEQUENTIAL_SCAN),
        nullptr);
    if (raw == INVALID_HANDLE_VALUE) return false;
    locks_.emplace_back(raw, CloseHandle);
    BY_HANDLE_FILE_INFORMATION info{};
    return GetFileType(raw) == FILE_TYPE_DISK &&
           GetFileInformationByHandle(raw, &info) &&
           !(info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) &&
           ((info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) == directory;
  }

  std::vector<Handle> locks_;
};

bool VerifySetup(HANDLE file, const std::atomic_bool& closed) {
  BCRYPT_HASH_HANDLE hash = nullptr;
  if (BCryptCreateHash(BCRYPT_SHA256_ALG_HANDLE, &hash, nullptr, 0, nullptr,
                       0, 0) < 0) return false;
  std::array<BYTE, 65536> buffer;
  std::array<BYTE, 32> digest{};
  DWORD read = 0;
  bool success = false;
  while (!closed.load() &&
         ReadFile(file, buffer.data(), static_cast<DWORD>(buffer.size()),
                  &read, nullptr)) {
    if (read == 0) {
      success = BCryptFinishHash(hash, digest.data(),
                                 static_cast<ULONG>(digest.size()), 0) >= 0;
      break;
    }
    if (BCryptHashData(hash, buffer.data(), read, 0) < 0) break;
  }
  BCryptDestroyHash(hash);
  if (!success) return false;
  constexpr char hex[] = "0123456789abcdef";
  std::string actual;
  for (const auto octet : digest) {
    actual.push_back(hex[octet >> 4]);
    actual.push_back(hex[octet & 15]);
  }
  return actual == kDigest;
}

struct Status {
  bool supported = false;
  bool can_install = false;
  bool can_uninstall = false;
  std::string control;

  Value Encode() const {
    return Value(flutter::EncodableMap{
        {Value("supported"), Value(supported)},
        {Value("installed"), Value(!control.empty())},
        {Value("controlPath"), control.empty() ? Value() : Value(control)},
        {Value("canInstall"), Value(can_install)},
        {Value("canUninstall"), Value(can_uninstall)}});
  }
};

bool Registered(const std::wstring& directory) {
  return !directory.empty() &&
         RegistrationMatches(kUninstallKey, L"InstallLocation", directory, true);
}

bool Installed(const std::wstring& directory) {
  const auto server = std::wstring(kClassKey) + L"\\InprocServer32";
  return Registered(directory) &&
         RegistrationMatches(kClassKey, L"EasyLinkOwner", L"EasyLinkLabs.EasyLinkCamera") &&
         RegistrationMatches(server.c_str(), nullptr, directory + kSource) &&
         RegistrationMatches(server.c_str(), L"ThreadingModel", L"Both") &&
         LockedFile().Open(directory + kSource) &&
         LockedFile().Open(directory + kControl);
}

Status Inspect(const std::atomic_bool& closed) {
  Status status;
  status.supported = Supported();
  if (!status.supported) return status;
  const auto directory = ComponentDirectory();
  if (Installed(directory)) status.control = Utf8(directory + kControl);
  status.can_uninstall = Registered(directory) &&
                         LockedFile().Open(directory + kUninstallerData) &&
                         LockedFile().Open(directory + kUninstaller);
  LockedFile setup;
  status.can_install = kSetupIncluded && !directory.empty() &&
                       setup.Open(SetupPath()) && VerifySetup(setup.file(), closed);
  return status;
}

bool MutexPresent(const wchar_t* name) {
  Handle mutex(OpenMutexW(SYNCHRONIZE, FALSE, name), CloseHandle);
  return mutex || GetLastError() == ERROR_ACCESS_DENIED;
}

const char* RunInstaller(HWND window, bool install,
                         const std::atomic_bool& closed) {
  if (!Supported()) return "unsupported";
  if (MutexPresent(L"Local\\EasyLinkCamera.Active.v1") ||
      MutexPresent(L"Global\\EasyLinkCamera.Install.v1")) return "busy";
  const auto directory = ComponentDirectory();
  if (directory.empty() || (install ? !kSetupIncluded : !Registered(directory))) {
    return "missing";
  }
  const auto path = install ? SetupPath() : directory + kUninstaller;
  LockedFile executable;
  LockedFile data;
  if (!executable.Open(path) ||
      (!install && !data.Open(directory + kUninstallerData))) return "missing";
  if (install && !VerifySetup(executable.file(), closed)) return "failed";

  wchar_t system[MAX_PATH]{};
  const UINT length = GetSystemDirectoryW(system, MAX_PATH);
  if (!length || length >= MAX_PATH) return "failed";
  SHELLEXECUTEINFOW launch{};
  launch.cbSize = sizeof(launch);
  launch.hwnd = window;
  launch.lpVerb = L"runas";
  launch.lpFile = path.c_str();
  launch.lpDirectory = system;
  launch.fMask = SEE_MASK_NOCLOSEPROCESS | SEE_MASK_NOASYNC | SEE_MASK_FLAG_NO_UI;
  launch.nShow = SW_SHOWNORMAL;
  if (closed.load()) return "cancelled";
  if (!ShellExecuteExW(&launch)) {
    return GetLastError() == ERROR_CANCELLED ? "cancelled" : "failed";
  }
  Handle process(launch.hProcess, CloseHandle);
  // Inno Setup removes its own protected uninstaller. The client-side setup
  // stays pinned through the bounded wait. Never wait for the camera server.
  if (!install) {
    data.Release();
    executable.Release();
  }
  if (!process) return "failed";
  const DWORD wait = WaitForSingleObject(process.get(), 180000);
  if (wait == WAIT_TIMEOUT) return "busy";
  DWORD code = 0;
  if (wait != WAIT_OBJECT_0 || !GetExitCodeProcess(process.get(), &code))
    return "failed";
  if (code == ERROR_CANCELLED || (install && (code == 2 || code == 5))) {
    return "cancelled";
  }
  if (code != 0) return "failed";
  const bool done = install ? Installed(directory) : !Registered(directory);
  return done ? "ok" : "failed";
}

}  // namespace

// The worker owns no engine or window object. Only the platform thread
// touches replies, including when the user closes the app during UAC.
struct CameraChannel::Request {
  std::vector<std::unique_ptr<Result>> replies;
  std::atomic_bool closed{false};
  std::atomic_bool ready{false};
  Value response;
};

CameraChannel::CameraChannel(HWND window, flutter::BinaryMessenger* messenger)
    : channel_(messenger, "io.easylinklabs.easylink/camera",
               &flutter::StandardMethodCodec::GetInstance()) {
  channel_.SetMethodCallHandler(
      [this, window](const flutter::MethodCall<Value>& call,
                     std::unique_ptr<Result> reply) {
        const bool query = call.method_name() == "status";
        const bool install = call.method_name() == "install";
        if (!query && !install && call.method_name() != "uninstall") {
          reply->NotImplemented();
          return;
        }
        if (call.arguments() && !call.arguments()->IsNull()) {
          reply->Error("invalid_arguments");
          return;
        }
        auto& slot = query ? status_ : action_;
        if (slot) {
          if (query) {
            slot->replies.push_back(std::move(reply));
          } else {
            reply->Success(Value("busy"));
          }
          return;
        }
        auto request = std::make_shared<Request>();
        request->replies.push_back(std::move(reply));
        slot = request;
        std::thread([request, window, query, install]() {
          const HRESULT hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
          if (FAILED(hr)) {
            request->response = query ? Status().Encode() : Value("failed");
          } else {
            request->response =
                query ? Inspect(request->closed).Encode()
                      : Value(RunInstaller(window, install, request->closed));
            CoUninitialize();
          }
          request->ready = true;
          if (!request->closed.load()) PostMessageW(window, kReady, 0, 0);
        }).detach();
      });
}

void CameraChannel::Deliver() {
  for (auto slot : {&status_, &action_}) {
    if (!*slot || !(*slot)->ready.load()) continue;
    auto request = std::move(*slot);
    for (auto& reply : request->replies) reply->Success(request->response);
    request->replies.clear();
  }
}

CameraChannel::~CameraChannel() {
  channel_.SetMethodCallHandler(nullptr);
  for (auto request : {status_, action_}) {
    if (!request) continue;
    request->closed = true;
    for (auto& reply : request->replies) reply->Error("closed");
    request->replies.clear();
  }
}
