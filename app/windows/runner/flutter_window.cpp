#include "flutter_window.h"

#include <optional>
#include <shellapi.h>
#include "resource.h"

namespace {
constexpr UINT kTrayMessage = WM_APP + 0x53B;
void Tray(HWND window, DWORD operation) {
  NOTIFYICONDATAW icon{};
  icon.cbSize = sizeof(icon);
  icon.hWnd = window;
  icon.uID = 1;
  icon.uFlags = NIF_ICON | NIF_TIP | NIF_MESSAGE;
  icon.uCallbackMessage = kTrayMessage;
  icon.hIcon = LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  wcscpy_s(icon.szTip, L"EasyLink");
  Shell_NotifyIconW(operation, &icon);
}
}  // namespace

#include "camera_channel.h"
#include "audio_routes.h"
#include "thumbnail_channel.h"
#include "flutter/generated_plugin_registrant.h"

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
  if (message == WM_DESTROY) Tray(hwnd, NIM_DELETE);
  if (message == recreated && recreated != 0) Tray(hwnd, NIM_ADD);
  if (message == kTrayMessage) {
    if (lparam == WM_LBUTTONUP || lparam == WM_RBUTTONUP) {
      ShowWindow(hwnd, IsIconic(hwnd) ? SW_RESTORE : SW_SHOW);
      SetForegroundWindow(hwnd);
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
