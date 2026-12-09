#pragma once

#include <opencv2/core.hpp>

#include <memory>
#include <string>

namespace LiquidAI {

// Fills disoccluded background regions behind the foreground subject using LaMa
// ONNX inpainting so wide-angle parallax motion exposes plausible texture.
class BackgroundInpainter final {
public:
    BackgroundInpainter();
    ~BackgroundInpainter();
    BackgroundInpainter(const BackgroundInpainter &) = delete;
    BackgroundInpainter &operator=(const BackgroundInpainter &) = delete;

    cv::Mat inpaint(const cv::Mat &bgr, const cv::Mat &mask, std::string *error);

private:
    struct Runtime;
    std::unique_ptr<Runtime> m_runtime;
};

} // namespace LiquidAI
