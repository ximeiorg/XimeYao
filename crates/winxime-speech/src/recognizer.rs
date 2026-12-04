//! 流式识别器：包在 `xime-infer` 的 candle 模型外面，与 macOS 同一套内核。
//!
//! ## 旧实现 vs 现在
//!
//! 旧实现直接封装 sherpa-onnx 的 `OnlineRecognizer`（真流式 transducer）。
//! sherpa 已从共享层移除（candle 统一推理），现在改用
//! [`xime_speech_service::StreamSession`]：**分块编码 + 滚动窗口重解码**，
//! 1 秒一块喂进去，内部按静音自动定稿整句。
//!
//! 对外 API 与旧实现保持一致（`open` / `accept_pcm16` / `accept_pcm32f` /
//! `partial_text` / `finalize` / `reset` / `is_endpoint`），所以
//! `winxime-server` 的 worker、IPC、设置页都不用改。
//!
//! ## 两处行为差异（有意为之）
//!
//! 1. **静音不再结束会话**：旧实现靠 sherpa 的端点检测，停顿 1.2 秒就把整段会话
//!    结束掉。新内核里停顿只是**定稿当前段**（`StreamSession` 内部处理），用户
//!    可以停顿后继续往下说。因此 [`StreamingRecognizer::is_endpoint`] 恒为
//!    `false`——会话只由用户「停止」结束，结束时的 [`StreamingRecognizer::finalize`]
//!    返回全部已定稿文本。
//! 2. **partial 是「定稿 + 预览」**：`StreamSession` 把已稳定的前缀放进
//!    `committed`，未稳定的尾巴放 `partial`。这里把两者拼起来给界面显示，
//!    与旧实现「离屏缓冲区里的当前句子」在视觉上等价。

use std::path::Path;
use std::time::Instant;

use xime_speech_service::engine;
use xime_speech_service::{
    DeviceKind, Progress, Recognizer, StreamSession, StreamTuning, DType,
};

use crate::registry::AsrModelProfile;

/// 模型音频塔要求的采样率（[`xime_speech_service::StreamSession`] 按 1 秒块编码）。
const TARGET_RATE: u32 = 16_000;

/// 执行后端。`Cuda` 变体只在启用 `cuda` feature 的分包里存在——CPU 包编译期
/// 就无法表达 GPU（误用被编译器挡下）；CUDA 包里仍可显式选 `Cpu`。
#[derive(Clone, Copy, Debug, PartialEq, Eq, Default)]
pub enum SpeechProvider {
    /// CPU（默认；int8/小模型单线程即可接近实时）。
    #[default]
    Cpu,
    /// NVIDIA GPU（CUDA）。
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

    /// 对应的 candle 设备。
    fn device(self) -> DeviceKind {
        match self {
            Self::Cpu => DeviceKind::Cpu,
            #[cfg(feature = "cuda")]
            Self::Cuda => DeviceKind::Cuda,
        }
    }

    /// 对应的流式调参：GPU 用长窗口（8 秒），CPU 用短窗口（2 秒）。
    ///
    /// 窗口越长越连贯，但每轮重解码成本随之上涨；CPU 上 8 秒窗口的解码耗时
    /// 会超过说话速度，表现为「越说越卡」。
    fn tuning(self) -> StreamTuning {
        match self {
            Self::Cpu => StreamTuning::cpu(),
            #[cfg(feature = "cuda")]
            Self::Cuda => StreamTuning::gpu(),
        }
    }
}

/// 推理配置（模型目录由宿主解析，这里只放运行参数）。
#[derive(Clone, Debug)]
pub struct SpeechConfig {
    /// 推理线程数（旧 sherpa 的 intra-op 并行；candle 侧由设备自身调度，
    /// 字段保留是为了不改调用方）。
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
    /// 模型装载失败：文件损坏、与当前后端不匹配，或显存不足。
    #[error("识别器创建失败（provider = {provider}）：模型文件损坏或运行库缺失")]
    CreateFailed { provider: &'static str },
    /// 本端尚未接入识别后端（不再使用：candle 已经接入）。
    #[error("本地语音尚未接入本版本")]
    Unavailable,
}

/// 一路流式识别会话：模型 + 分块缓冲 + 流式状态机。
pub struct StreamingRecognizer {
    /// candle 侧的识别器（Qwen3-ASR / Fun-ASR-Nano / Whisper 按模型目录自动选）。
    engine: Box<dyn Recognizer>,
    /// 分块编码 + 窗口重解码的状态机。
    session: StreamSession,
    /// 还没攒够 1 秒的样本（16k 单声道）。
    pending: Vec<f32>,
    /// 上一轮 feed 的结果（暂未用于对外接口，保留给诊断）。
    last_progress: Progress,
}

impl StreamingRecognizer {
    /// 从模型目录装载识别器。
    ///
    /// `profile` 只用来在错误信息里给出模型 id；**文件布局由模型目录自己决定**
    /// （`config.json` + `model.safetensors` + 分词器），不再有 sherpa 那套
    /// encoder/decoder/joiner/tokens 四件套。
    pub fn open(
        profile: &AsrModelProfile,
        model_dir: &Path,
        config: &SpeechConfig,
    ) -> Result<Self, SpeechError> {
        if !model_dir.is_dir() {
            return Err(SpeechError::MissingModel {
                path: model_dir.to_string_lossy().into_owned(),
            });
        }
        let provider = config.provider;
        let engine = engine::load(model_dir, provider.device(), DType::F32).map_err(|error| {
            tracing::warn!(
                "语音模型装载失败（{}/{provider}）：{error}",
                profile.id,
                provider = provider.as_str()
            );
            SpeechError::CreateFailed {
                provider: provider.as_str(),
            }
        })?;
        Ok(Self {
            engine,
            session: StreamSession::new(provider.tuning()),
            pending: Vec::with_capacity(TARGET_RATE as usize),
            last_progress: Progress::default(),
        })
    }

    /// 喂入一帧 PCM（16bit 单声道）。
    pub fn accept_pcm16(&mut self, sample_rate: i32, samples: &[i16]) {
        let floats: Vec<f32> = samples.iter().map(|&s| s as f32 / 32768.0).collect();
        self.feed(sample_rate, &floats);
    }

    /// 喂入一帧 PCM（32bit 浮点 [-1, 1]，单声道）。WASAPI 采集的原生格式。
    pub fn accept_pcm32f(&mut self, sample_rate: i32, samples: &[f32]) {
        self.feed(sample_rate, samples);
    }

    /// 当前可见文本 = 已定稿 + 未定稿预览。
    pub fn partial_text(&self) -> String {
        let mut text = self.session.committed().to_string();
        text.push_str(&self.session.partial());
        text
    }

    /// 结束整段会话，返回全部已定稿文本。
    pub fn finalize(&mut self) -> String {
        match self.session.finish(&mut *self.engine) {
            Ok(text) if !text.is_empty() => text,
            Ok(_) => self.session.committed().to_string(),
            Err(error) => {
                tracing::warn!("语音收尾解码失败：{error}");
                self.session.committed().to_string()
            }
        }
    }

    /// 丢弃当前会话状态，准备下一次听写。
    pub fn reset(&mut self) {
        self.pending.clear();
        self.session = StreamSession::new(self.session.tuning().clone());
    }

    /// 端点检测：**恒为 false**（见模块文档第 1 条）。
    ///
    /// 新内核按静音自动定稿段落，但会话本身由用户结束；提前返回 true 会让
    /// `winxime-server` 在第一次停顿时就结束整段听写。
    pub fn is_endpoint(&self) -> bool {
        false
    }

    /// 统一入口：转 16k、算电平、攒够 1 秒喂给状态机。
    fn feed(&mut self, sample_rate: i32, samples: &[f32]) {
        let rate = sample_rate.max(1) as u32;
        let resampled;
        let pcm = if rate == TARGET_RATE {
            samples
        } else {
            match xime_infer::asr::audio::resample(samples, rate, TARGET_RATE) {
                Ok(v) => {
                    resampled = v;
                    &resampled
                }
                Err(error) => {
                    tracing::warn!("音频重采样失败（{rate} → {TARGET_RATE}）：{error}");
                    return;
                }
            }
        };
        self.pending.extend_from_slice(pcm);

        // 1 秒一块喂进去：模型的音频塔按 100 个 mel 帧（= 1 秒）编码。
        while self.pending.len() >= TARGET_RATE as usize {
            let chunk: Vec<f32> = self.pending.drain(..TARGET_RATE as usize).collect();
            let level = level_of(&chunk);
            self.last_progress = self
                .session
                .feed(&mut *self.engine, &chunk, level, Instant::now())
                .unwrap_or_default();
        }
    }
}

/// 一块音频的电平（0–255），用于状态机的静音判断。
fn level_of(samples: &[f32]) -> u8 {
    if samples.is_empty() {
        return 0;
    }
    let sum: f32 = samples.iter().map(|s| s * s).sum();
    let rms = (sum / samples.len() as f32).sqrt();
    // -60 dBFS ~ 0 dBFS 映射到 0–255；留一点底噪阈值，避免安静时被判成有声。
    let db = 20.0 * rms.max(1e-6).log10();
    let normalized = ((db + 60.0) / 60.0).clamp(0.0, 1.0);
    (normalized * 255.0) as u8
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn silence_level_is_zero() {
        assert_eq!(level_of(&[0.0; 1600]), 0);
    }

    #[test]
    fn loud_signal_has_high_level() {
        let loud: Vec<f32> = (0..1600).map(|i| if i % 2 == 0 { 0.9 } else { -0.9 }).collect();
        assert!(level_of(&loud) > 200);
    }

    #[test]
    fn default_config_is_cpu() {
        let config = SpeechConfig::default();
        assert_eq!(config.provider, SpeechProvider::Cpu);
        assert_eq!(config.provider.as_str(), "cpu");
    }
}
