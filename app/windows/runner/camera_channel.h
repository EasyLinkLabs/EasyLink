#ifndef RUNNER_CAMERA_CHANNEL_H_
#define RUNNER_CAMERA_CHANNEL_H_

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>

class CameraChannel {
 public:
  static constexpr UINT kReady = WM_APP + 0x53A;
  CameraChannel(HWND window, flutter::BinaryMessenger* messenger);
  ~CameraChannel();

  // Called only by the window's platform thread.
  void Deliver();

 private:
  struct Request;
  flutter::MethodChannel<flutter::EncodableValue> channel_;
  std::shared_ptr<Request> status_;
  std::shared_ptr<Request> action_;
};

#endif  // RUNNER_CAMERA_CHANNEL_H_
