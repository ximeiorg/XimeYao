//! Windows 端本地语音。
//!
//! 与 macOS 共用同一套推理内核：模型装载、流式会话、设备选择都在
//! `xime-speech-service`（其内部走 candle 的 `xime-infer`）。两端的差别只在
//! **进程形态**：
//!
//! - macOS：输入法在 IMK 进程里，模型与麦克风放在独立的 `xime-speechd` 进程，
//!   客户端通过 JSON-line 协议调用；
//! - Windows：`winxime-server` 本来就是常驻后台进程、本来也持有麦克风（WASAPI），
//!   所以这里**进程内**直接用内核，不额外起守护进程。
//!
//! 模块划分：
//!
//! - [`registry`]：模型注册表（id / 展示名 / 下载信息）。注意模型目录布局已经
//!   改成 candle 的 `config.json + model.safetensors + tokenizer`，旧的
//!   encoder/decoder/joiner/tokens 四件套字段只对历史包有用，下载流程后续要
//!   换成 `xime-speech-service::Registry`；
//! - [`recognizer`]：对外保留 `StreamingRecognizer` 这层 API（`open` / 喂 PCM /
//!   partial / finalize），内部是 `StreamSession` 的分块编码 + 窗口重解码。

pub mod recognizer;
pub mod registry;

pub use recognizer::{SpeechConfig, SpeechError, SpeechProvider, StreamingRecognizer};
pub use registry::{AsrModelProfile, AsrModelRegistry, ModelChecksum};

/// 语音内核版本串（诊断/日志用）。
///
/// 旧实现返回 sherpa-onnx C 库版本；现在推理走 candle，
/// 这里返回内核 crate 的版本，便于在日志里确认「用的是哪套后端」。
pub fn backend_version() -> &'static str {
    concat!("candle via xime-speech-service ", env!("CARGO_PKG_VERSION"))
}

/// 兼容旧名字（原 `xime-speech` 的 `sherpa_version`）。
pub fn sherpa_version() -> &'static str {
    backend_version()
}
