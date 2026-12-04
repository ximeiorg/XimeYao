//! Windows 端本地语音。
//!
//! 共享层的 `xime-speech`（sherpa-onnx 封装）已在 libximecore `75d815d` 移除，
//! 推理统一改走 candle（`xime-infer` / `xime-speech-service`）。Windows 侧的
//! 识别器还没移植过去，所以这里拆成两半：
//!
//! - [`registry`]：**纯数据**的模型注册表，原样从旧 `xime-speech` 搬来。它只是
//!   「模型 id ↔ 文件角色 ↔ 下载地址/校验值」的映射，跟推理后端无关，继续可用；
//! - [`recognizer`]：与旧 API 同形的**占位实现**，`open()` 一律返回
//!   [`SpeechError::Unavailable`]。IPC 契约、设置页、下载流程照旧能编译运行，
//!   只是真正识别会明确报「未接入」，不会假装在工作。
//!
//! 移植识别器时（接 `xime-infer` 的流式 ASR）只需替换 `recognizer.rs`，本 crate
//! 的对外 API 不用动。

pub mod recognizer;
pub mod registry;

pub use recognizer::{SpeechConfig, SpeechError, SpeechProvider, StreamingRecognizer};
pub use registry::{AsrModelProfile, AsrModelRegistry, ModelChecksum};

/// 语音后端版本串（诊断/日志用）。
///
/// 旧实现返回 sherpa-onnx C 库版本；现在没有链接任何推理库，如实说明。
pub fn sherpa_version() -> &'static str {
    "not-linked (sherpa removed; windows recognizer not ported yet)"
}
