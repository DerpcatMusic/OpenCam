#include "opencam_texture.h"

#include <dlfcn.h>
#include <limits.h>
#include <unistd.h>

#include <cstdint>
#include <mutex>
#include <string>
#include <vector>

using FrameNotifyFn = void (*)(void*);
using SetNotifierFn = void (*)(void*, FrameNotifyFn, void*);
using CopyFrameFn = size_t (*)(void*, uint8_t*, size_t, uint32_t*, uint32_t*,
                               uint64_t*);

struct _OpencamTexture {
  FlPixelBufferTexture parent_instance;
  FlTextureRegistrar* registrar;
  void* engine_handle;
  void* core_lib;
  SetNotifierFn set_notifier;
  CopyFrameFn copy_frame;
  std::mutex* mutex;
  std::vector<uint8_t>* pixels;
  uint32_t width;
  uint32_t height;
};

G_DECLARE_FINAL_TYPE(OpencamTexture, opencam_texture, OPENCAM, TEXTURE,
                     FlPixelBufferTexture)
G_DEFINE_TYPE(OpencamTexture, opencam_texture, fl_pixel_buffer_texture_get_type())

// 2x2 dark Spectrum canvas placeholder (#111111 RGBA) returned before the first
// video frame arrives so FlPixelBufferTexture never receives FALSE + NULL GError.
static const uint8_t kPlaceholderPixels[16] = {
    0x11, 0x11, 0x11, 0xFF, 0x11, 0x11, 0x11, 0xFF,
    0x11, 0x11, 0x11, 0xFF, 0x11, 0x11, 0x11, 0xFF,
};

static gboolean opencam_texture_copy_pixels(FlPixelBufferTexture* texture,
                                            const uint8_t** out_buffer,
                                            uint32_t* width,
                                            uint32_t* height,
                                            GError** error) {
  OpencamTexture* self = OPENCAM_TEXTURE(texture);
  if (self->mutex == nullptr || self->pixels == nullptr) {
    *out_buffer = kPlaceholderPixels;
    *width = 2;
    *height = 2;
    return TRUE;
  }

  std::lock_guard<std::mutex> lock(*self->mutex);
  if (self->engine_handle == nullptr || self->copy_frame == nullptr) {
    *out_buffer = kPlaceholderPixels;
    *width = 2;
    *height = 2;
    return TRUE;
  }

  // Retry up to 3 times if frame dimensions grow between size query and pixel copy.
  for (int attempt = 0; attempt < 3; ++attempt) {
    uint32_t w = 0;
    uint32_t h = 0;
    uint64_t seq = 0;
    size_t needed =
        self->copy_frame(self->engine_handle, nullptr, 0, &w, &h, &seq);
    if (needed == 0 || w == 0 || h == 0) {
      break;
    }
    if (self->pixels->size() < needed) {
      self->pixels->resize(needed);
    }
    size_t copied = self->copy_frame(self->engine_handle, self->pixels->data(),
                                     self->pixels->size(), &w, &h, &seq);
    if (copied > 0 && copied <= self->pixels->size() &&
        copied == static_cast<size_t>(w) * static_cast<size_t>(h) * 4) {
      self->width = w;
      self->height = h;
      *out_buffer = self->pixels->data();
      *width = w;
      *height = h;
      return TRUE;
    }
  }

  // Keep displaying the last valid frame if available; otherwise return the 2x2 placeholder.
  if (self->width > 0 && self->height > 0 &&
      self->pixels->size() >=
          static_cast<size_t>(self->width) * static_cast<size_t>(self->height) * 4) {
    *out_buffer = self->pixels->data();
    *width = self->width;
    *height = self->height;
    return TRUE;
  }
  *out_buffer = kPlaceholderPixels;
  *width = 2;
  *height = 2;
  return TRUE;
}

static void opencam_texture_detach_engine(OpencamTexture* self) {
  if (self == nullptr) return;
  void* handle = nullptr;
  SetNotifierFn set_notifier = nullptr;
  if (self->mutex != nullptr) {
    std::lock_guard<std::mutex> lock(*self->mutex);
    handle = self->engine_handle;
    set_notifier = self->set_notifier;
    self->engine_handle = nullptr;
    self->copy_frame = nullptr;
  }
  // Unregister outside `self->mutex` to avoid lock inversion with Rust's notify mutex.
  // Rust holds its notify mutex across the callback, so once this returns no callback is in-flight.
  if (handle != nullptr && set_notifier != nullptr) {
    set_notifier(handle, nullptr, nullptr);
  }
}

static void opencam_texture_dispose(GObject* object) {
  OpencamTexture* self = OPENCAM_TEXTURE(object);
  opencam_texture_detach_engine(self);
  delete self->pixels;
  self->pixels = nullptr;
  delete self->mutex;
  self->mutex = nullptr;
  if (self->core_lib != nullptr) {
    dlclose(self->core_lib);
    self->core_lib = nullptr;
  }
  G_OBJECT_CLASS(opencam_texture_parent_class)->dispose(object);
}

static void opencam_texture_class_init(OpencamTextureClass* klass) {
  FL_PIXEL_BUFFER_TEXTURE_CLASS(klass)->copy_pixels =
      opencam_texture_copy_pixels;
  G_OBJECT_CLASS(klass)->dispose = opencam_texture_dispose;
}

static void opencam_texture_init(OpencamTexture* self) {
  self->registrar = nullptr;
  self->engine_handle = nullptr;
  self->core_lib = nullptr;
  self->set_notifier = nullptr;
  self->copy_frame = nullptr;
  self->mutex = new std::mutex();
  self->pixels = new std::vector<uint8_t>();
  self->width = 0;
  self->height = 0;
}

static void on_frame_ready(void* ctx) {
  OpencamTexture* self = OPENCAM_TEXTURE(ctx);
  if (self != nullptr && self->registrar != nullptr) {
    fl_texture_registrar_mark_texture_frame_available(self->registrar,
                                                      FL_TEXTURE(self));
  }
}

static void* open_core_library() {
  char exe_path[PATH_MAX];
  ssize_t len = readlink("/proc/self/exe", exe_path, sizeof(exe_path) - 1);
  if (len > 0) {
    exe_path[len] = '\0';
    std::string dir(exe_path);
    auto slash = dir.rfind('/');
    if (slash != std::string::npos) {
      std::string bundled = dir.substr(0, slash) + "/lib/libopencam_core.so";
      if (void* lib = dlopen(bundled.c_str(), RTLD_LAZY)) {
        return lib;
      }
    }
  }
  if (void* lib = dlopen("libopencam_core.so", RTLD_LAZY | RTLD_NOLOAD)) {
    return lib;
  }
  return dlopen("libopencam_core.so", RTLD_LAZY);
}

struct PluginState {
  FlTextureRegistrar* registrar;
  OpencamTexture* texture;
};

static void method_call_cb(FlMethodChannel* channel,
                           FlMethodCall* method_call,
                           gpointer user_data) {
  auto* state = static_cast<PluginState*>(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);

  g_autoptr(FlMethodResponse) response = nullptr;

  if (g_strcmp0(method, "attach") == 0) {
    int64_t raw_addr = 0;
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_INT) {
      raw_addr = fl_value_get_int(args);
    }
    if (raw_addr == 0) {
      response = FL_METHOD_RESPONSE(fl_method_error_response_new(
          "INVALID_HANDLE", "Expected non-zero engine handle", nullptr));
    } else {
      void* lib = open_core_library();
      auto set_notifier = lib != nullptr
                              ? reinterpret_cast<SetNotifierFn>(
                                    dlsym(lib, "opencam_set_frame_notifier"))
                              : nullptr;
      auto copy_frame = lib != nullptr
                            ? reinterpret_cast<CopyFrameFn>(
                                  dlsym(lib, "opencam_copy_latest_frame"))
                            : nullptr;

      if (lib == nullptr || set_notifier == nullptr || copy_frame == nullptr) {
        if (lib != nullptr) dlclose(lib);
        response = FL_METHOD_RESPONSE(fl_method_error_response_new(
            "CORE_MISSING",
            "Could not resolve libopencam_core.so frame symbols", nullptr));
      } else {
        if (state->texture != nullptr) {
          opencam_texture_detach_engine(state->texture);
          fl_texture_registrar_unregister_texture(state->registrar,
                                                  FL_TEXTURE(state->texture));
          g_clear_object(&state->texture);
        }

        OpencamTexture* tex =
            OPENCAM_TEXTURE(g_object_new(opencam_texture_get_type(), nullptr));
        tex->registrar = state->registrar;
        tex->core_lib = lib;
        tex->set_notifier = set_notifier;
        tex->copy_frame = copy_frame;
        tex->engine_handle =
            reinterpret_cast<void*>(static_cast<uintptr_t>(raw_addr));

        fl_texture_registrar_register_texture(state->registrar,
                                              FL_TEXTURE(tex));
        tex->set_notifier(tex->engine_handle, on_frame_ready, tex);
        state->texture = tex;

        g_autoptr(FlValue) result =
            fl_value_new_int(fl_texture_get_id(FL_TEXTURE(tex)));
        response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
      }
    }
  } else if (g_strcmp0(method, "detach") == 0) {
    if (state->texture != nullptr) {
      opencam_texture_detach_engine(state->texture);
      fl_texture_registrar_unregister_texture(state->registrar,
                                              FL_TEXTURE(state->texture));
      g_clear_object(&state->texture);
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  fl_method_call_respond(method_call, response, nullptr);
}

static void plugin_state_free(gpointer data) {
  auto* state = static_cast<PluginState*>(data);
  if (state->texture != nullptr) {
    opencam_texture_detach_engine(state->texture);
    fl_texture_registrar_unregister_texture(state->registrar,
                                            FL_TEXTURE(state->texture));
    g_clear_object(&state->texture);
  }
  delete state;
}

void opencam_register_texture_plugin(FlPluginRegistry* registry) {
  g_autoptr(FlPluginRegistrar) registrar =
      fl_plugin_registry_get_registrar_for_plugin(registry, "OpencamTexture");
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlMethodChannel* channel = fl_method_channel_new(
      fl_plugin_registrar_get_messenger(registrar), "opencam/texture",
      FL_METHOD_CODEC(codec));

  auto* state = new PluginState{
      fl_plugin_registrar_get_texture_registrar(registrar), nullptr};
  fl_method_channel_set_method_call_handler(channel, method_call_cb, state,
                                            plugin_state_free);
  g_object_unref(channel);
}
