#ifndef RUNNER_OPENCAM_TEXTURE_H_
#define RUNNER_OPENCAM_TEXTURE_H_

#include <flutter/plugin_registrar_windows.h>

#include <memory>

class OpencamTexturePlugin {
 public:
  explicit OpencamTexturePlugin(flutter::PluginRegistrarWindows* registrar);
  ~OpencamTexturePlugin();

  OpencamTexturePlugin(const OpencamTexturePlugin&) = delete;
  OpencamTexturePlugin& operator=(const OpencamTexturePlugin&) = delete;

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

#endif  // RUNNER_OPENCAM_TEXTURE_H_
