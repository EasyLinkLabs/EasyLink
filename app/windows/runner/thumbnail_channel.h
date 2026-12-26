#pragma once

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>
#include <vector>

class ThumbnailChannel {
 public:
  static constexpr UINT kReady = WM_APP + 0x53D;
  ThumbnailChannel(HWND window, flutter::BinaryMessenger* messenger);
  ~ThumbnailChannel();
  void Deliver();

 private:
  struct Request;
  flutter::MethodChannel<flutter::EncodableValue> channel_;
  std::vector<std::shared_ptr<Request>> pending_;
};
