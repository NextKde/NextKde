#include "BackgroundInpainter.h"

#include <LiquidAI/ModelManager.h>

#include <onnxruntime_cxx_api.h>

#include <opencv2/imgproc.hpp>

#include <algorithm>
#include <array>
#include <cmath>
#include <vector>

namespace LiquidAI {

namespace {
constexpr int modelSize = 512;
constexpr int modelPixels = modelSize * modelSize;
} // namespace

struct BackgroundInpainter::Runtime {
    Ort::Env env{ORT_LOGGING_LEVEL_WARNING, "liquid-ai-inpaint"};
    std::unique_ptr<Ort::Session> session;
    std::string imageInputName = "image";
    std::string maskInputName = "mask";
    std::string outputName = "output";
    bool unavailable = false;
};

BackgroundInpainter::BackgroundInpainter()
    : m_runtime(std::make_unique<Runtime>())
{
}

BackgroundInpainter::~BackgroundInpainter() = default;

cv::Mat BackgroundInpainter::inpaint(const cv::Mat &bgr, const cv::Mat &mask,
                                     std::string *error)
{
    try {
        if (bgr.empty() || bgr.type() != CV_8UC3 || mask.empty()
            || mask.size() != bgr.size()) {
            if (error) *error = "背景补全输入格式无效";
            return {};
        }
        if (m_runtime->unavailable) {
            if (error) *error = "背景补全模型在当前 worker 中不可用";
            return {};
        }
        if (!m_runtime->session) {
            std::filesystem::path modelPath;
            ModelManager manager;
            if (!manager.ensureInpaintLaMa(&modelPath, error)) {
                m_runtime->unavailable = true;
                return {};
            }
            Ort::SessionOptions options;
            options.SetIntraOpNumThreads(4);
            options.SetGraphOptimizationLevel(GraphOptimizationLevel::ORT_ENABLE_ALL);
            auto session = std::make_unique<Ort::Session>(
                m_runtime->env, modelPath.c_str(), options);
            if (session->GetInputCount() < 2 || session->GetOutputCount() < 1) {
                if (error) *error = "背景补全模型输入输出数量与版本契约不匹配";
                m_runtime->unavailable = true;
                return {};
            }
            Ort::AllocatorWithDefaultOptions alloc;
            for (size_t i = 0; i < session->GetInputCount(); ++i) {
                const auto ti = session->GetInputTypeInfo(i);
                const auto shape = ti.GetTensorTypeAndShapeInfo().GetShape();
                const std::string name = session->GetInputNameAllocated(i, alloc).get();
                if (shape.size() == 4 && shape[1] == 3)
                    m_runtime->imageInputName = name;
                else if (shape.size() == 4 && shape[1] == 1)
                    m_runtime->maskInputName = name;
            }
            m_runtime->outputName = session->GetOutputNameAllocated(0, alloc).get();
            m_runtime->session = std::move(session);
        }

        cv::Mat rgb, smallRgb, smallMask;
        cv::cvtColor(bgr, rgb, cv::COLOR_BGR2RGB);
        cv::resize(rgb, smallRgb, cv::Size(modelSize, modelSize), 0, 0, cv::INTER_AREA);
        cv::resize(mask, smallMask, cv::Size(modelSize, modelSize), 0, 0, cv::INTER_AREA);

        std::vector<float> imageTensor(3 * modelPixels);
        std::vector<float> maskTensor(modelPixels);
        for (int y = 0; y < modelSize; ++y) {
            const auto *rgbRow = smallRgb.ptr<cv::Vec3b>(y);
            const auto *maskRow = smallMask.ptr<uchar>(y);
            for (int x = 0; x < modelSize; ++x) {
                const int idx = y * modelSize + x;
                const bool masked = maskRow[x] > 12;
                maskTensor[idx] = masked ? 1.0f : 0.0f;
                for (int c = 0; c < 3; ++c)
                    imageTensor[c * modelPixels + idx] = masked ? 0.0f : (rgbRow[x][c] / 255.0f);
            }
        }

        auto memory = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
        constexpr std::array<int64_t, 4> imageShape{1, 3, modelSize, modelSize};
        constexpr std::array<int64_t, 4> maskShape{1, 1, modelSize, modelSize};
        std::array<Ort::Value, 2> inputs{
            Ort::Value::CreateTensor<float>(memory, imageTensor.data(), imageTensor.size(),
                                            imageShape.data(), imageShape.size()),
            Ort::Value::CreateTensor<float>(memory, maskTensor.data(), maskTensor.size(),
                                            maskShape.data(), maskShape.size()),
        };
        const char *inputNames[] = {
            m_runtime->imageInputName.c_str(),
            m_runtime->maskInputName.c_str(),
        };
        const char *outputNames[] = {m_runtime->outputName.c_str()};
        auto outputs = m_runtime->session->Run(
            Ort::RunOptions{nullptr}, inputNames, inputs.data(), inputs.size(),
            outputNames, 1);

        const auto outInfo = outputs[0].GetTensorTypeAndShapeInfo();
        const auto outShape = outInfo.GetShape();
        if (outInfo.GetElementType() != ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT
            || outShape.size() != 4 || outShape[1] != 3
            || outShape[2] != modelSize || outShape[3] != modelSize) {
            if (error) *error = "背景补全模型输出形状与版本契约不匹配";
            return {};
        }

        const float *outData = outputs[0].GetTensorData<float>();
        float maxVal = 0.0f;
        for (int i = 0; i < 3 * modelPixels; ++i)
            maxVal = std::max(maxVal, outData[i]);
        const float scale = (maxVal <= 2.0f) ? 255.0f : 1.0f;

        cv::Mat outBgr(modelSize, modelSize, CV_8UC3);
        for (int y = 0; y < modelSize; ++y) {
            auto *row = outBgr.ptr<cv::Vec3b>(y);
            for (int x = 0; x < modelSize; ++x) {
                const int idx = y * modelSize + x;
                const float r = std::clamp(outData[0 * modelPixels + idx] * scale, 0.0f, 255.0f);
                const float g = std::clamp(outData[1 * modelPixels + idx] * scale, 0.0f, 255.0f);
                const float b = std::clamp(outData[2 * modelPixels + idx] * scale, 0.0f, 255.0f);
                row[x] = cv::Vec3b(
                    static_cast<uchar>(std::lround(b)),
                    static_cast<uchar>(std::lround(g)),
                    static_cast<uchar>(std::lround(r)));
            }
        }

        cv::Mat fullInpainted;
        cv::resize(outBgr, fullInpainted, bgr.size(), 0, 0, cv::INTER_CUBIC);

        // Preserve original sharp wallpaper pixels everywhere outside the dilated
        // subject mask, blending smoothly along the mask boundary.
        cv::Mat feather;
        cv::GaussianBlur(mask, feather, cv::Size(), 4.0);
        cv::Mat origFloat, inpaintFloat, alphaFloat, alpha3;
        bgr.convertTo(origFloat, CV_32FC3, 1.0 / 255.0);
        fullInpainted.convertTo(inpaintFloat, CV_32FC3, 1.0 / 255.0);
        feather.convertTo(alphaFloat, CV_32F, 1.0 / 255.0);
        cv::cvtColor(alphaFloat, alpha3, cv::COLOR_GRAY2BGR);
        cv::Mat blended = inpaintFloat.mul(alpha3)
            + origFloat.mul(cv::Scalar::all(1.0) - alpha3);
        blended.convertTo(blended, CV_8UC3, 255.0);
        return blended;
    } catch (const Ort::Exception &exception) {
        if (error) *error = exception.what();
        return {};
    } catch (const cv::Exception &exception) {
        if (error) *error = exception.what();
        return {};
    } catch (const std::exception &exception) {
        if (error) *error = exception.what();
        return {};
    }
}

} // namespace LiquidAI
