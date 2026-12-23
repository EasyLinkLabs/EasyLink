#pragma once

#include <windows.h>
#include <mmdeviceapi.h>
#include <wrl/client.h>
#include <atomic>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

// Core Audio callbacks run off the platform thread. Never probe, wait or
// invoke Flutter here. No callback retains a pointer to the window object.
class AudioRoutes {
 public:
  static constexpr UINT kChanged = WM_APP + 0x53C;
  AudioRoutes(HWND window, flutter::BinaryMessenger* messenger)
      : channel_(messenger, "io.easylinklabs.easylink/audio-routes",
                 &flutter::StandardMethodCodec::GetInstance()) {
    if (SUCCEEDED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
          CLSCTX_INPROC_SERVER, IID_PPV_ARGS(enumerator_.GetAddressOf())))) {
      listener_.Attach(new Listener(window));
      if (FAILED(enumerator_->RegisterEndpointNotificationCallback(listener_.Get())))
        listener_.Reset();
    }
  }
  ~AudioRoutes() {
    if (listener_) {
      listener_->target.store(nullptr);
      enumerator_->UnregisterEndpointNotificationCallback(listener_.Get());
    }
  }
  void Deliver() { channel_.InvokeMethod("changed", nullptr); }

 private:
  class Listener final : public IMMNotificationClient {
    std::atomic<ULONG> refs_{1};
    HRESULT Changed() {
      if (HWND hwnd = target.load()) PostMessageW(hwnd, kChanged, 0, 0);
      return S_OK;
    }
   public:
    std::atomic<HWND> target;
    explicit Listener(HWND window) : target(window) {}
    ULONG STDMETHODCALLTYPE AddRef() override { return ++refs_; }
    ULONG STDMETHODCALLTYPE Release() override {
      const auto left = --refs_;
      if (!left) delete this;
      return left;
    }
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void** out) override {
      if (!out) return E_POINTER;
      *out = nullptr;
      if (id != __uuidof(IUnknown) && id != __uuidof(IMMNotificationClient))
        return E_NOINTERFACE;
      *out = static_cast<IMMNotificationClient*>(this);
      AddRef();
      return S_OK;
    }
    HRESULT STDMETHODCALLTYPE OnDefaultDeviceChanged(EDataFlow flow, ERole, LPCWSTR) override {
      return flow == eCapture ? S_OK : Changed();
    }
    HRESULT STDMETHODCALLTYPE OnDeviceAdded(LPCWSTR) override { return Changed(); }
    HRESULT STDMETHODCALLTYPE OnDeviceRemoved(LPCWSTR) override { return Changed(); }
    HRESULT STDMETHODCALLTYPE OnDeviceStateChanged(LPCWSTR, DWORD) override { return Changed(); }
    HRESULT STDMETHODCALLTYPE OnPropertyValueChanged(LPCWSTR, const PROPERTYKEY) override {
      return S_OK;
    }
  };
  Microsoft::WRL::ComPtr<IMMDeviceEnumerator> enumerator_;
  Microsoft::WRL::ComPtr<Listener> listener_;
  flutter::MethodChannel<flutter::EncodableValue> channel_;
};
