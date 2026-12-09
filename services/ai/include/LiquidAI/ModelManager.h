#pragma once

#include <filesystem>
#include <string>
#include <functional>
#include <cstdint>

namespace LiquidAI {

class ModelManager final {
public:
    using Progress = std::function<void(const std::string &, std::int64_t, std::int64_t)>;
    // Scoped by the worker's current request; never retained by the UI.
    static thread_local Progress progress;
    bool ensureDepthAnythingV2Small(std::filesystem::path *path,
                                    std::string *error) const;
    bool ensureForegroundBiRefNet(std::filesystem::path *path,
                                  std::string *error) const;
    bool ensureInpaintLaMa(std::filesystem::path *path,
                           std::string *error) const;
    static std::string resolvedModelSha256(const std::string &fileName,
                                           const char *fallbackSha256);

    static constexpr const char *modelId = "depth-anything-v2-small-vits-onnx-v1";
    static constexpr const char *modelSha256 =
        "46c4e8eeda3a27f34701831b6a2ec7753d7b38779b215acb5633424703deed8f";
    static constexpr const char *birefnetModelSha256 =
        "5600024376f572a557870a5eb0afb1e5961636bef4e1e22132025467d0f03333";
    static constexpr const char *foregroundModelSha256 = birefnetModelSha256;
    static constexpr const char *inpaintModelSha256 =
        "1faef5301d78db7dda502fe59966957ec4b79dd64e16f03ed96913c7a4eb68d6";
};

} // namespace LiquidAI
