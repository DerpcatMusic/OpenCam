#include "opencam_texture.h"

#include <windows.h>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <flutter/texture_registrar.h>

#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

namespace {

using FrameNotifyFn = void (*)(void*);
using SetNotifierFn = void (*)(void*, FrameNotifyFn, void*);
using CopyFrameFn = size_t (*)(void*, uint8_t*, size_t, uint32_t*, uint32_t*,
                               uint64_t*);

struct FrameSlice {
  std::vector<uint8_t> pixels;
  FlutterDesktopPixelBuffer buffer{};
};

void ReleaseFrameSlice(void* release_context) {
  delete static_cast<FrameSlice*>(release_context);
}

HMODULE OpenCoreLibrary() {
  char exe_path[MAX_PATH] = {};
  DWORD len = GetModuleFileNameA(nullptr, exe_path, MAX_PATH);
  if (len > 0 && len < MAX_PATH) {
    std::string dir(exe_path, len);
    auto slash = dir.find_last_of("\\/");
    if (slash != std::string::npos) {
      std::string bundled = dir.substr(0, slash + 1) + "opencam_core.dll";
      if (HMODULE mod = LoadLibraryA(bundled.c_str())) {
        return mod;
      }
    }
  }
  return LoadLibraryA("opencam_core.dll");
}

}  // namespace

struct OpencamTexturePlugin::Impl {
  flutter::TextureRegistrar* texture_registrar = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel;
  std::unique_ptr<flutter::TextureVariant> texture_variant;

  std::mutex mutex;
  HMODULE core_lib = nullptr;
  void* engine_handle = nullptr;
  SetNotifierFn set_notifier = nullptr;
  CopyFrameFn copy_frame = nullptr;
  int64_t texture_id = -1;

  static void OnFrameReady(void* ctx) {
    auto* self = static_cast<Impl*>(ctx);
    if (self != nullptr && self->texture_registrar != nullptr &&
        self->texture_id >= 0) {
      self->texture_registrar->MarkTextureFrameAvailable(self->texture_id);
    }
  }

  void Detach() {
    void* handle = nullptr;
    SetNotifierFn setter = nullptr;
    int64_t id = -1;
    HMODULE lib = nullptr;
    {
      std::lock_guard<std::mutex> lock(mutex);
      handle = engine_handle;
      setter = set_notifier;
      id = texture_id;
      lib = core_lib;
      engine_handle = nullptr;
      copy_frame = nullptr;
      set_notifier = nullptr;
      texture_id = -1;
      core_lib = nullptr;
    }

    if (handle != nullptr && setter != nullptr) {
      setter(handle, nullptr, nullptr);
    }
    if (id >= 0 && texture_registrar != nullptr) {
      texture_registrar->UnregisterTexture(id);
    }
    texture_variant.reset();
    if (lib != nullptr) {
      FreeLibrary(lib);
    }
  }

  const FlutterDesktopPixelBuffer* CopyPixels() {
    std::lock_guard<std::mutex> lock(mutex);
    if (engine_handle == nullptr || copy_frame == nullptr) {
      return nullptr;
    }
    for (int attempt = 0; attempt < 3; ++attempt) {
      uint32_t w = 0;
      uint32_t h = 0;
      uint64_t seq = 0;
      size_t needed = copy_frame(engine_handle, nullptr, 0, &w, &h, &seq);
      if (needed == 0 || w == 0 || h == 0) {
        return nullptr;
      }
      auto slice = std::make_unique<FrameSlice>();
      slice->pixels.resize(needed);
      size_t copied = copy_frame(engine_handle, slice->pixels.data(),
                                 slice->pixels.size(), &w, &h, &seq);
      size_t expected = static_cast<size_t>(w) * static_cast<size_t>(h) * 4;
      if (copied > 0 && copied == expected) {
        slice->buffer.buffer = slice->pixels.data();
        slice->buffer.width = w;
        slice->buffer.height = h;
        slice->buffer.release_callback = ReleaseFrameSlice;
        slice->buffer.release_context = slice.get();
        auto* raw = slice.release();
        return &raw->buffer;
      }
    }
    return nullptr;
  }

  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
    if (call.method_name() == "attach") {
      int64_t raw_addr = 0;
      if (call.arguments() != nullptr) {
        if (const auto* v64 = std::get_if<int64_t>(call.arguments())) {
          raw_addr = *v64;
        } else if (const auto* v32 = std::get_if<int32_t>(call.arguments())) {
          raw_addr = static_cast<int64_t>(*v32);
        }
      }
      if (raw_addr == 0) {
        result->Error("INVALID_HANDLE", "Expected non-zero engine handle");
        return;
      }
      HMODULE lib = OpenCoreLibrary();
      auto setter = lib != nullptr
                        ? reinterpret_cast<SetNotifierFn>(
                              GetProcAddress(lib, "opencam_set_frame_notifier"))
                        : nullptr;
      auto copy_fn = lib != nullptr
                         ? reinterpret_cast<CopyFrameFn>(
                               GetProcAddress(lib, "opencam_copy_latest_frame"))
                         : nullptr;
      if (lib == nullptr || setter == nullptr || copy_fn == nullptr) {
        if (lib != nullptr) FreeLibrary(lib);
        result->Error("CORE_MISSING",
                      "Could not resolve opencam_core.dll frame symbols");
        return;
      }

      Detach();

      {
        std::lock_guard<std::mutex> lock(mutex);
        core_lib = lib;
        engine_handle =
            reinterpret_cast<void*>(static_cast<uintptr_t>(raw_addr));
        set_notifier = setter;
        copy_frame = copy_fn;
      }

      texture_variant = std::make_unique<flutter::TextureVariant>(
          flutter::PixelBufferTexture(
              [this](size_t, size_t) -> const FlutterDesktopPixelBuffer* {
                return CopyPixels();
              }));
      int64_t id = texture_registrar->RegisterTexture(texture_variant.get());
      {
        std::lock_guard<std::mutex> lock(mutex);
        texture_id = id;
      }
      setter(reinterpret_cast<void*>(static_cast<uintptr_t>(raw_addr)),
             &Impl::OnFrameReady, this);
      result->Success(flutter::EncodableValue(id));
    } else if (call.method_name() == "detach") {
      Detach();
      result->Success();
    } else {
      result->NotImplemented();
    }
  }
};

OpencamTexturePlugin::OpencamTexturePlugin(
    flutter::PluginRegistrarWindows* registrar)
    : impl_(std::make_unique<Impl>()) {
  impl_->texture_registrar = registrar->texture_registrar();
  impl_->channel =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          registrar->messenger(), "opencam/texture",
          &flutter::StandardMethodCodec::GetInstance());
  impl_->channel->SetMethodCallHandler(
      [impl = impl_.get()](const auto& call, auto result) {
        impl->HandleMethodCall(call, std::move(result));
      });
}

OpencamTexturePlugin::~OpencamTexturePlugin() {
  if (impl_) {
    impl_->Detach();
  }
}
