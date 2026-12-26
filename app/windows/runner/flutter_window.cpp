#include "flutter_window.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <optional>
#include <shellapi.h>
#include <string>

#include "audio_routes.h"
#include "camera_channel.h"
#include "flutter/generated_plugin_registrant.h"
#include "resource.h"
#include "thumbnail_channel.h"

namespace {
constexpr UINT kTrayMessage = WM_APP + 0x53B;
constexpr UINT kRestoreMessage = WM_APP + 0x53E;
constexpr wchar_t kHiddenInTray[] = L"EasyLinkLabs.EasyLink.HiddenInTray";

bool Tray(HWND window, DWORD operation) {
  NOTIFYICONDATAW icon{};
  icon.cbSize = sizeof(icon);
  icon.hWnd = window;
  icon.uID = 1;
  icon.uFlags = NIF_ICON | NIF_TIP | NIF_MESSAGE;
  icon.uCallbackMessage = kTrayMessage;
  icon.hIcon = LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  wcscpy_s(icon.szTip, L"EasyLink");
  return Shell_NotifyIconW(operation, &icon) != FALSE;
}

void ShowEasyLink(HWND window) {
  RemovePropW(window, kHiddenInTray);
  ShowWindow(window, IsIconic(window) ? SW_RESTORE : SW_SHOW);
  SetForegroundWindow(window);
}

void ShowTrayMenu(HWND window, bool english) {
  POINT point{};
  if (!GetCursorPos(&point)) return;
  HMENU menu = CreatePopupMenu();
  if (!menu) return;
  constexpr int kOpen = 1;
  constexpr int kExit = 2;
  AppendMenuW(menu, MF_STRING, kOpen,
              english ? L"Open EasyLink" : L"\u6253\u5f00 EasyLink");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kExit, english ? L"Exit" : L"\u9000\u51fa");

  // The foreground owner and WM_NULL let the menu dismiss on outside clicks.
  SetForegroundWindow(window);
  const int command = TrackPopupMenuEx(
      menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON | TPM_BOTTOMALIGN |
                TPM_RIGHTALIGN,
      point.x, point.y, window, nullptr);
  DestroyMenu(menu);
  PostMessageW(window, WM_NULL, 0, 0);
  if (command == kOpen) {
    ShowEasyLink(window);
  } else if (command == kExit) {
    PostMessageW(window, WM_CLOSE, 0, 0);
  }
}
}  // namespace

bool FlutterWindow::RestoreHiddenInstance() {
  // Installed and debug builds can run side by side. Only wake the same exe.
  HWND other = nullptr;
  while ((other = FindWindowExW(nullptr, other, nullptr, L"EasyLink")) != nullptr) {
    if (!GetPropW(other, kHiddenInTray)) continue;
    DWORD pid = 0;
    GetWindowThreadProcessId(other, &pid);
    HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (!process) continue;
    constexpr DWORD capacity = 32768;
    std::wstring path(capacity, L'\0');
    DWORD length = capacity;
    const BOOL found = QueryFullProcessImageNameW(process, 0, path.data(), &length);
    CloseHandle(process);
    if (!found) continue;
    std::wstring current(capacity, L'\0');
    const DWORD size = GetModuleFileNameW(nullptr, current.data(), capacity);
    if (!size || size == capacity || _wcsicmp(path.c_str(), current.c_str()) != 0) {
      continue;
    }
    AllowSetForegroundWindow(pid);
    if (PostMessageW(other, kRestoreMessage, 0, 0)) return true;
  }
  return false;
}

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  // The messenger owns the handler for the lifetime of this engine.
  flutter::MethodChannel<flutter::EncodableValue> tray(
      flutter_controller_->engine()->messenger(), "io.easylinklabs.easylink/tray",
      &flutter::StandardMethodCodec::GetInstance());
  tray.SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() != "setEnglish") return result->NotImplemented();
    if (const auto* english = std::get_if<bool>(call.arguments())) {
      tray_english_ = *english;
    }
    result->Success();
  });
  audio_routes_ = std::make_unique<AudioRoutes>(GetHandle(), flutter_controller_->engine()->messenger());
  camera_channel_ = std::make_unique<CameraChannel>(
      GetHandle(), flutter_controller_->engine()->messenger());
  thumbnail_channel_ = std::make_unique<ThumbnailChannel>(
      GetHandle(), flutter_controller_->engine()->messenger());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
    Tray(GetHandle(), NIM_ADD);
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  thumbnail_channel_.reset();
  audio_routes_.reset();
  camera_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  static const UINT recreated = RegisterWindowMessageW(L"TaskbarCreated");
  if (message == WM_DESTROY) {
    RemovePropW(hwnd, kHiddenInTray);
    Tray(hwnd, NIM_DELETE);
  }
  if (message == recreated && recreated != 0) {
    if (!Tray(hwnd, NIM_ADD) && !Tray(hwnd, NIM_MODIFY) &&
        GetPropW(hwnd, kHiddenInTray)) {
      RemovePropW(hwnd, kHiddenInTray);
      ShowWindow(hwnd, SW_SHOWMINNOACTIVE);
    }
    return 0;
  }
  // Only intercept user close commands (X and Alt+F4). Leave WM_CLOSE to
  // Flutter for explicit Exit, shutdown and the Windows installer.
  if (message == WM_SYSCOMMAND && (wparam & 0xFFF0u) == SC_CLOSE) {
    if ((Tray(hwnd, NIM_MODIFY) || Tray(hwnd, NIM_ADD)) &&
        SetPropW(hwnd, kHiddenInTray, hwnd)) {
      ShowWindow(hwnd, SW_HIDE);
    } else {
      ShowWindow(hwnd, SW_MINIMIZE);
    }
    return 0;
  }
  if (message == kRestoreMessage) {
    ShowEasyLink(hwnd);
    return 0;
  }
  if (message == kTrayMessage) {
    if (lparam == WM_LBUTTONUP || lparam == NIN_SELECT || lparam == NIN_KEYSELECT) {
      ShowEasyLink(hwnd);
    } else if (lparam == WM_RBUTTONUP || lparam == WM_CONTEXTMENU) {
      ShowTrayMenu(hwnd, tray_english_);
    }
    return 0;
  }
  if (message == AudioRoutes::kChanged) {
    if (audio_routes_) audio_routes_->Deliver();
    return 0;
  }
  if (message == ThumbnailChannel::kReady) {
    if (thumbnail_channel_) thumbnail_channel_->Deliver();
    return 0;
  }
  if (message == CameraChannel::kReady) {
    if (camera_channel_) {
      camera_channel_->Deliver();
    }
    return 0;
  }
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
