# 安卓低延迟音频测试

Galaxy S10 上的 RustDesk 1.4.9 没有请求低延迟输出，实际进入
`AUDIO_OUTPUT_FLAG_DEEP_BUFFER`。40 次系统采样的音轨延迟估计为
252–274 ms，其中已包含 60–80 ms 的 AudioTrack 待播队列。

使用 `android-low-latency` 编译特性启用安卓专用输出入口：

```sh
cargo ndk --platform 21 --target aarch64-linux-android build --locked --release \
  --features flutter,hwcodec,android-low-latency
```

此入口使用已有版本的 Oboe，请求共享的 48 kHz 双声道浮点低延迟输出，
打开后按设备实际 burst 请求两倍 burst 的播放缓冲。系统没有授予低延迟
模式、48 kHz 输出，或打开、调节缓冲、启动失败时，执行原有 CPAL 输出路径。
解码、重采样、音量及现有播放队列继续使用原来的实现。

启用成功的日志包含：

```text
Android low latency audio started: sample_rate=48000, channels=2, frames_per_burst=..., buffer_frames=..., capacity_frames=...
```

回退日志以 `Android low latency audio unavailable; using default output:` 开头。
两处日志最多每 5 秒输出一次。

设备验证应在持续播放音频时检查实际输出模式、采样率、缓冲、音轨延迟及欠载。
AAudio MMAP 输出需结合 `dumpsys media.aaudio` 检查；AudioTrack 输出使用
`dumpsys media.audio_flinger`。系统音轨延迟估计包括待播队列，不能重复相加。
两台手机扬声器的实际声差需用同步录音测量。

回归范围：

- `Cargo.toml` / `Cargo.lock`：增加可选编译特性，并直接引用已锁定的 Oboe 0.6.1。
- `src/client.rs`：安卓启用该特性时，在原有音频启动前尝试专用入口。
- 新模块 `src/client/android_audio_output.rs`：请求并启动低延迟输出，提供三个针对配置与失败回退的回归测试。

特性默认关闭；关闭时执行原有实现。Mac、iPhone 和其他平台不编译这个入口。
