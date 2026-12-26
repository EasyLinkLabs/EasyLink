#include "thumbnail_channel.h"

#include <flutter/standard_method_codec.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <algorithm>
#include <atomic>
#include <cstdlib>
#include <cstring>
#include <string>
#include <thread>
#include <utility>

namespace {
using Microsoft::WRL::ComPtr;
using Value = flutter::EncodableValue;
using Result = flutter::MethodResult<Value>;
using Bytes = std::vector<uint8_t>;

std::wstring LocalPath(const Value* args) {
  const auto* map = std::get_if<flutter::EncodableMap>(args);
  if (!map) return {};
  const auto it = map->find(Value("path"));
  if (it == map->end()) return {};
  const auto* path = std::get_if<std::string>(&it->second);
  if (!path || path->size() < 4 || path->size() > 131072 ||
      (*path)[1] != ':' || ((*path)[2] != '\\' && (*path)[2] != '/') ||
      path->find(':', 2) != std::string::npos ||
      path->find('\0') != std::string::npos) return {};
  const int count = static_cast<int>(path->size());
  std::wstring result(path->size(), L'\0');
  const int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                       path->data(), count, result.data(), count);
  if (!size) return {};
  result.resize(size);
  std::replace(result.begin(), result.end(), L'/', L'\\');
  return result;
}

std::pair<UINT, UINT> ScaledSize(UINT width, UINT height) {
  constexpr UINT edge = 192;
  const UINT divisor = std::max({width, height, edge});
  return {std::max(1u, (width * edge + divisor / 2) / divisor),
          std::max(1u, (height * edge + divisor / 2) / divisor)};
}

// Convert RGB32 directly to a small top-down BMP. Avoid a second full-size
// frame, on-disk thumbnails and the shell's choice of video poster.
Bytes Thumbnail(const BYTE* data, DWORD length, UINT width, UINT height,
                LONG stride, UINT rotation, bool mirror = false) {
  const auto pitch = static_cast<uint64_t>(std::abs(static_cast<int64_t>(stride)));
  if (!width || !height || width > 8192 || height > 8192 ||
      pitch < width * 4 || pitch * height > length) return {};

  const auto [w, h] = ScaledSize(width, height);
  const bool swap = rotation == 90 || rotation == 270;
  const UINT columns = swap ? h : w;
  BITMAPINFOHEADER info{};
  info.biSize = sizeof(info);
  info.biWidth = static_cast<LONG>(columns);
  info.biHeight = -static_cast<LONG>(swap ? w : h);
  info.biPlanes = 1;
  info.biBitCount = 32;
  info.biSizeImage = w * h * 4;
  BITMAPFILEHEADER header{};
  header.bfType = 0x4d42;
  header.bfOffBits = sizeof(header) + sizeof(info);
  header.bfSize = header.bfOffBits + info.biSizeImage;
  Bytes bmp(header.bfSize);
  std::memcpy(bmp.data(), &header, sizeof(header));
  std::memcpy(bmp.data() + sizeof(header), &info, sizeof(info));

  for (UINT y = 0; y < h; ++y) {
    for (UINT x = 0; x < w; ++x) {
      UINT dx = x, dy = y;
      if (rotation == 90) {
        dx = h - 1 - y;
        dy = x;
      } else if (rotation == 180) {
        dx = w - 1 - x;
        dy = h - 1 - y;
      } else if (rotation == 270) {
        dx = y;
        dy = w - 1 - x;
      }
      if (mirror) dx = columns - 1 - dx;
      BYTE* pixel = bmp.data() + header.bfOffBits + (dy * columns + dx) * 4;
      UINT b = 0, g = 0, r = 0, count = 0;
      for (UINT j = y * height / h; j < (y + 1) * height / h; ++j) {
        const BYTE* row = data + pitch * (stride < 0 ? height - 1 - j : j);
        for (UINT i = x * width / w; i < (x + 1) * width / w; ++i) {
          b += row[i * 4];
          g += row[i * 4 + 1];
          r += row[i * 4 + 2];
          ++count;
        }
      }
      pixel[0] = static_cast<BYTE>(b / count);
      pixel[1] = static_cast<BYTE>(g / count);
      pixel[2] = static_cast<BYTE>(r / count);
      pixel[3] = 255;
    }
  }
  return bmp;
}

bool SafeSize(UINT width, UINT height) {
  return width && height && width <= 8192 && height <= 8192 &&
         width * height <= 36'000'000;
}

bool LocalFile(const std::wstring& path) {
  const UINT drive = GetDriveTypeW(path.substr(0, 3).c_str());
  if (drive != DRIVE_FIXED && drive != DRIVE_REMOVABLE) return false;
  const DWORD flags = GetFileAttributesW(path.c_str());
  return flags != INVALID_FILE_ATTRIBUTES &&
         !(flags & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT |
                    FILE_ATTRIBUTE_OFFLINE));
}

UINT Orientation(IWICBitmapFrameDecode* frame) {
  ComPtr<IWICMetadataQueryReader> metadata;
  if (FAILED(frame->GetMetadataQueryReader(&metadata)) || !metadata) return 1;
  for (auto key : {L"/ifd/{ushort=274}", L"/app1/ifd/{ushort=274}"}) {
    PROPVARIANT tag{};
    UINT value = 0;
    if (SUCCEEDED(metadata->GetMetadataByName(key, &tag)) && tag.vt == VT_UI2)
      value = tag.uiVal;
    PropVariantClear(&tag);
    if (value >= 1 && value <= 8) return value;
  }
  return 1;
}

Bytes ImageThumbnail(const std::wstring& path) {
  ComPtr<IWICImagingFactory> factory;
  ComPtr<IWICBitmapDecoder> decoder;
  ComPtr<IWICBitmapFrameDecode> frame;
  if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(factory.GetAddressOf()))) ||
      FAILED(factory->CreateDecoderFromFilename(path.c_str(), nullptr, GENERIC_READ,
                                               WICDecodeMetadataCacheOnDemand, &decoder)) ||
      FAILED(decoder->GetFrame(0, &frame))) return {};

  // Never expand a very large still just for the file list. Prefer the
  // embedded preview where available, otherwise downscale in the WIC pipeline.
  ComPtr<IWICBitmapSource> source;
  if (FAILED(frame->GetThumbnail(&source)) || !source) source = frame;
  UINT width = 0, height = 0;
  if (FAILED(source->GetSize(&width, &height)) || !SafeSize(width, height)) return {};
  const auto [w, h] = ScaledSize(width, height);
  ComPtr<IWICBitmapScaler> scaler;
  ComPtr<IWICBitmapSource> rgb;
  Bytes pixels(w * h * 4);
  if (FAILED(factory->CreateBitmapScaler(&scaler)) ||
      FAILED(scaler->Initialize(source.Get(), w, h, WICBitmapInterpolationModeFant)) ||
      FAILED(WICConvertBitmapSource(GUID_WICPixelFormat32bppBGR, scaler.Get(), &rgb)) ||
      FAILED(rgb->CopyPixels(nullptr, w * 4, w * h * 4, pixels.data()))) return {};

  const UINT tag = Orientation(frame.Get());
  constexpr UINT rotation[] = {0, 0, 0, 180, 180, 90, 90, 270, 270};
  return Thumbnail(pixels.data(), w * h * 4, w, h, static_cast<LONG>(w * 4),
                   rotation[tag], tag == 2 || tag == 4 || tag == 5 || tag == 7);
}

bool Dimensions(IMFMediaType* type, UINT& width, UINT& height) {
  return SUCCEEDED(MFGetAttributeSize(type, MF_MT_FRAME_SIZE, &width, &height)) &&
         SafeSize(width, height);
}

Bytes FirstFrame(const std::wstring& path) {
  // The Windows SDK declares these special DWORD indices as signed enums.
  constexpr DWORD video = static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM);
  constexpr DWORD allStreams = static_cast<DWORD>(MF_SOURCE_READER_ALL_STREAMS);

  // Open a local byte stream, never a URL. Select just the video track.
  ComPtr<IMFByteStream> stream;
  ComPtr<IMFAttributes> options;
  ComPtr<IMFSourceReader> reader;
  ComPtr<IMFMediaType> native, rgb;
  UINT width = 0, height = 0;
  if (FAILED(MFCreateFile(MF_ACCESSMODE_READ, MF_OPENMODE_FAIL_IF_NOT_EXIST,
                          MF_FILEFLAGS_NONE, path.c_str(), &stream)) ||
      FAILED(MFCreateAttributes(&options, 1)) ||
      FAILED(options->SetUINT32(MF_SOURCE_READER_ENABLE_VIDEO_PROCESSING, TRUE)) ||
      FAILED(MFCreateSourceReaderFromByteStream(stream.Get(), options.Get(), &reader)) ||
      FAILED(reader->SetStreamSelection(allStreams, FALSE)) ||
      FAILED(reader->SetStreamSelection(video, TRUE)) ||
      FAILED(reader->GetNativeMediaType(video, 0, &native)) ||
      !Dimensions(native.Get(), width, height) ||
      FAILED(MFCreateMediaType(&rgb)) ||
      FAILED(rgb->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video)) ||
      FAILED(rgb->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32)) ||
      FAILED(reader->SetCurrentMediaType(video, nullptr, rgb.Get()))) return {};

  ComPtr<IMFSample> sample;
  // A few stream ticks or format changes may precede the first frame.
  for (int attempt = 0; attempt < 16 && !sample; ++attempt) {
    DWORD status = 0;
    if (FAILED(reader->ReadSample(video, 0, nullptr, &status, nullptr, &sample)) ||
        (status & (MF_SOURCE_READERF_ERROR | MF_SOURCE_READERF_ENDOFSTREAM))) return {};
  }
  ComPtr<IMFMediaType> output;
  ComPtr<IMFMediaBuffer> buffer;
  GUID format{};
  if (!sample || FAILED(reader->GetCurrentMediaType(video, &output)) ||
      FAILED(output->GetGUID(MF_MT_SUBTYPE, &format)) || format != MFVideoFormat_RGB32 ||
      !Dimensions(output.Get(), width, height) ||
      FAILED(sample->ConvertToContiguousBuffer(&buffer))) return {};

  const UINT rotation = MFGetAttributeUINT32(native.Get(), MF_MT_VIDEO_ROTATION, 0);
  LONG stride = 0;
  if (FAILED(MFGetStrideForBitmapInfoHeader(format.Data1, width, &stride))) return {};
  stride = static_cast<LONG>(MFGetAttributeUINT32(
      output.Get(), MF_MT_DEFAULT_STRIDE, static_cast<UINT32>(stride)));
  BYTE* data = nullptr;
  DWORD length = 0;
  if (FAILED(buffer->Lock(&data, nullptr, &length))) return {};
  auto image = Thumbnail(data, length, width, height, stride, rotation);
  buffer->Unlock();
  return image;
}
}  // namespace

// Only the platform thread accesses Flutter results. Decoders can finish
// independently after the window closes without retaining the engine.
struct ThumbnailChannel::Request {
  std::unique_ptr<Result> reply;
  std::atomic_bool ready{false};
  std::atomic_bool closed{false};
  Bytes bytes;
};

ThumbnailChannel::ThumbnailChannel(HWND window, flutter::BinaryMessenger* messenger)
    : channel_(messenger, "io.easylinklabs.easylink/thumbnail",
               &flutter::StandardMethodCodec::GetInstance()) {
  channel_.SetMethodCallHandler(
      [this, window](const flutter::MethodCall<Value>& call,
                     std::unique_ptr<Result> reply) {
        const bool image = call.method_name() == "imageThumbnail";
        if (!image && call.method_name() != "videoFrame") return reply->NotImplemented();
        const auto path = LocalPath(call.arguments());
        if (path.empty() || pending_.size() >= 4) return reply->Success();
        auto request = std::make_shared<Request>();
        request->reply = std::move(reply);
        pending_.push_back(request);
        std::thread([window, request, path, image]() {
          if (LocalFile(path) && SUCCEEDED(CoInitializeEx(nullptr, COINIT_MULTITHREADED))) {
            if (image) {
              request->bytes = ImageThumbnail(path);
            } else if (SUCCEEDED(MFStartup(MF_VERSION))) {
              request->bytes = FirstFrame(path);
              MFShutdown();
            }
            CoUninitialize();
          }
          request->ready = true;
          if (!request->closed.load()) PostMessageW(window, kReady, 0, 0);
        }).detach();
      });
}

void ThumbnailChannel::Deliver() {
  for (auto it = pending_.begin(); it != pending_.end();) {
    if (!(*it)->ready.load()) {
      ++it;
      continue;
    }
    auto request = std::move(*it);
    it = pending_.erase(it);
    if (request->bytes.empty()) {
      request->reply->Success();
    } else {
      request->reply->Success(Value(std::move(request->bytes)));
    }
    request->reply.reset();
  }
}

ThumbnailChannel::~ThumbnailChannel() {
  channel_.SetMethodCallHandler(nullptr);
  for (auto& request : pending_) {
    request->closed = true;
    request->reply->Success();
    request->reply.reset();
  }
}
