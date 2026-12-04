//! 流式识别器——**占位实现**。
//!
//! 原来的实现直接封装 sherpa-onnx 的 `OnlineRecognizer`；那个依赖已随
//! libximecore `75d815d` 从共享层移除，Windows 侧的识别器尚未移植到 candle。
//!
//! 这里保留与旧实现**完全相同的类型和方法签名**，但：
//!
//! - [`StreamingRecognizer::open`] 恒返回 [`SpeechError::Unavailable`]；
//! - 其余方法（喂音频 / 取 partial / finalize / endpoint）在拿到实例后才有意义，
//!   而实例永远拿不到，所以都是空实现。
//!
//! 这样 winxime-server 的 worker、IPC、设置页、模型下载流程都能照常编译运行，
//! 用户点「开始语音」时会收到明确的「本地语音未接入」错误，而不是静默失败或
//! 假装识别出一段空文本。
//!
//! 移植时只改本文件：接入 `xime-infer` 的流式 ASR（或其它后端），把
//! `open()` 换成真正装载模型，其余方法按原语义实现即可，调用方一行都不用动。

use std::path::Path;

use crate::registry::AsrModelProfile;

/// 执行后端。`Cuda` 变体只在启用 `cuda` feature 的分包里存在——CPU 包编译期
/// 就无法表达 GPU（误用被编译器挡下）；CUDA 包里仍可显式选 `Cpu`。
#[derive(Clone, Copy, Debug, PartialEq, Eq, Default)]
pub enum SpeechProvider {
    /// CPU EP（默认）。
    #[default]
    Cpu,
    /// NVIDIA GPU（CUDA EP）。
    #[cfg(feature = "cuda")]
    Cuda,
}

impl SpeechProvider {
    /// 后端字符串（日志/诊断用）。
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Cpu => "cpu",
            #[cfg(feature = "cuda")]
            Self::Cuda => "cuda",
        }
    }
}

/// 推理配置（不含模型路径——模型目录由宿主解析）。
#[derive(Clone, Debug)]
pub struct SpeechConfig {
    /// 推理线程数。
    pub num_threads: i32,
    /// 执行后端。
    pub provider: SpeechProvider,
}

impl Default for SpeechConfig {
    fn default() -> Self {
        Self {
            num_threads: 2,
            provider: SpeechProvider::Cpu,
        }
    }
}

#[derive(Debug, thiserror::Error)]
pub enum SpeechError {
    /// 模型目录里缺角色文件（多半是没下载/解压不完整）。
    #[error("模型文件缺失：{path}（请先在设置中下载语音模型）")]
    MissingModel { path: String },
    /// 识别器创建失败（旧的 sherpa 实现里是文件损坏或 GPU 运行库缺失）。
    #[error("识别器创建失败（provider = {provider}）：模型文件损坏或运行库缺失")]
    CreateFailed { provider: &'static str },
    /// **本端尚未接入识别后端**：Windows 的识别器还没移植到 candle。
    ///
    /// 与 `CreateFailed` 分开，是为了让界面能说清「不是你的模型坏了，是这个版本
    /// 还没接语音」。
    #[error("本地语音尚未接入本版本（sherpa 已从共享层移除，Windows 识别器待移植）")]
    Unavailable,
}

/// 一路流式识别会话（占位：永远构造不出来）。
pub struct StreamingRecognizer {
    /// 私有字段占位，防止外部结构体字面量构造。
    _private: (),
}

impl StreamingRecognizer {
    /// 从模型目录装载识别器——**当前恒失败**（见模块文档）。
    pub fn open(
        _profile: &AsrModelProfile,
        _model_dir: &Path,
        _config: &SpeechConfig,
    ) -> Result<Self, SpeechError> {
        Err(SpeechError::Unavailable)
    }

    /// 喂入一帧 PCM（16bit 单声道）。
    pub fn accept_pcm16(&mut self, _sample_rate: i32, _samples: &[i16]) {}

    /// 喂入一帧 PCM（32bit 浮点 [-1, 1]，单声道）。
    pub fn accept_pcm32f(&mut self, _sample_rate: i32, _samples: &[f32]) {}

    /// 当前（部分）识别文本；占位实现恒为空串。
    pub fn partial_text(&self) -> String {
        String::new()
    }

    /// 结束一句，返回最终文本；占位实现恒为空串。
    pub fn finalize(&mut self) -> String {
        String::new()
    }

    /// 丢弃未定文本、换新流。
    pub fn reset(&mut self) {}

    /// 端点检测（尾部静音到达阈值）。
    pub fn is_endpoint(&self) -> bool {
        false
    }
}
