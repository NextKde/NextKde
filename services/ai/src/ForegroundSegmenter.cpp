#include "ForegroundSegmenter.h"

#include <LiquidAI/ModelManager.h>

#include <onnxruntime_cxx_api.h>

#include <opencv2/imgproc.hpp>

#include <algorithm>
#include <array>
#include <cmath>
#include <vector>

namespace LiquidAI {

namespace {
constexpr int inputSize = 1024;
constexpr int inputPixels = inputSize * inputSize;

std::vector<float> preprocess(const cv::Mat &bgr)
{
    cv::Mat rgb, resized;
    cv::cvtColor(bgr, rgb, cv::COLOR_BGR2RGB);
    cv::resize(rgb, resized, cv::Size(inputSize, inputSize),
               0, 0, cv::INTER_AREA);
    constexpr std::array<float, 3> mean{0.485f, 0.456f, 0.406f};
    constexpr std::array<float, 3> stddev{0.229f, 0.224f, 0.225f};
    std::vector<float> tensor(3 * inputPixels);
    for (int y = 0; y < inputSize; ++y) {
        const auto *row = resized.ptr<cv::Vec3b>(y);
        for (int x = 0; x < inputSize; ++x) {
            for (int channel = 0; channel < 3; ++channel)
                tensor[channel * inputPixels + y * inputSize + x]
                    = (row[x][channel] / 255.0f - mean[channel])
                        / stddev[channel];
        }
    }
    return tensor;
}
} // namespace

struct ForegroundSegmenter::Runtime {
    Ort::Env env{ORT_LOGGING_LEVEL_WARNING, "liquid-ai-foreground"};
    std::unique_ptr<Ort::Session> session;
    std::string inputName;
    std::string outputName;
    bool unavailable = false;
};

ForegroundSegmenter::ForegroundSegmenter()
    : m_runtime(std::make_unique<Runtime>())
{
}

ForegroundSegmenter::~ForegroundSegmenter() = default;

cv::Mat ForegroundSegmenter::segment(const cv::Mat &bgr, std::string *error)
{
    try {
        if (bgr.empty() || bgr.type() != CV_8UC3) {
            *error = "前景分割输入格式无效";
            return {};
        }
        if (m_runtime->unavailable) {
            *error = "前景模型在当前 worker 中不可用";
            return {};
        }
        if (!m_runtime->session) {
            std::filesystem::path modelPath;
            ModelManager manager;
            if (!manager.ensureForegroundBiRefNet(&modelPath, error)) {
                m_runtime->unavailable = true;
                return {};
            }
            Ort::SessionOptions options;
            options.SetIntraOpNumThreads(4);
            options.SetGraphOptimizationLevel(GraphOptimizationLevel::ORT_ENABLE_ALL);
            auto session = std::make_unique<Ort::Session>(
                m_runtime->env, modelPath.c_str(), options);
            if (session->GetInputCount() < 1 || session->GetOutputCount() < 1) {
                *error = "前景模型输入输出数量与版本契约不匹配";
                m_runtime->unavailable = true;
                return {};
            }
            const auto inType = session->GetInputTypeInfo(0);
            const auto inShape = inType.GetTensorTypeAndShapeInfo().GetShape();
            const auto elemType = inType.GetTensorTypeAndShapeInfo().GetElementType();
            if (elemType != ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT
                || inShape.size() != 4 || inShape[1] != 3
                || (inShape[2] > 0 && inShape[2] != inputSize)
                || (inShape[3] > 0 && inShape[3] != inputSize)) {
                *error = "前景模型输入形状与版本契约不匹配";
                m_runtime->unavailable = true;
                return {};
            }
            Ort::AllocatorWithDefaultOptions alloc;
            m_runtime->inputName = session->GetInputNameAllocated(0, alloc).get();
            m_runtime->outputName = session->GetOutputNameAllocated(0, alloc).get();
            m_runtime->session = std::move(session);
        }

        std::vector<float> pixels = preprocess(bgr);
        constexpr std::array<int64_t, 4> shape{1, 3, inputSize, inputSize};
        auto memory = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
        auto input = Ort::Value::CreateTensor<float>(memory, pixels.data(),
                         pixels.size(), shape.data(), shape.size());
        const char *inputNames[] = {m_runtime->inputName.c_str()};
        const char *outputNames[] = {m_runtime->outputName.c_str()};
        auto outputs = m_runtime->session->Run(Ort::RunOptions{nullptr}, inputNames,
                                                &input, 1, outputNames, 1);
        const auto outInfo = outputs[0].GetTensorTypeAndShapeInfo();
        const auto outShape = outInfo.GetShape();
        if (outInfo.GetElementType() != ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT
            || outShape.size() != 4 || outShape[0] != 1 || outShape[1] != 1
            || outShape[2] != inputSize || outShape[3] != inputSize) {
            *error = "前景模型输出形状与版本契约不匹配";
            return {};
        }

        const float *logits = outputs[0].GetTensorData<float>();
        cv::Mat alpha(inputSize, inputSize, CV_8UC1);
        for (int y = 0; y < inputSize; ++y) {
            auto *row = alpha.ptr<uchar>(y);
            for (int x = 0; x < inputSize; ++x) {
                const float v = logits[y * inputSize + x];
                const float prob = 1.0f / (1.0f + std::exp(-std::clamp(v, -40.0f, 40.0f)));
                row[x] = static_cast<uchar>(std::lround(std::clamp(prob, 0.0f, 1.0f) * 255.0f));
            }
        }
        cv::Mat resized;
        cv::resize(alpha, resized, bgr.size(), 0, 0, cv::INTER_LINEAR);
        return resized;
    } catch (const Ort::Exception &exception) {
        *error = exception.what();
        return {};
    } catch (const cv::Exception &exception) {
        *error = exception.what();
        return {};
    } catch (const std::exception &exception) {
        *error = exception.what();
        return {};
    }
}

} // namespace LiquidAI
