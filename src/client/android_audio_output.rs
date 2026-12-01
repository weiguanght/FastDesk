use super::{audio_playback, create_audio_resampler, AudioFormat, AudioHandler, ResultType};
use hbb_common::{anyhow::anyhow, bail, log};
use oboe::{AudioOutputStream, AudioStream, AudioStreamBase, AudioStreamSafe};
use std::cell::RefCell;

const SAMPLE_RATE: u32 = 48_000;
const CHANNELS: usize = 2;

fn output_builder() -> oboe::AudioStreamBuilder<oboe::Output, oboe::Stereo, f32> {
    oboe::AudioStreamBuilder::default()
        .set_stereo()
        .set_format::<f32>()
        .set_sample_rate(SAMPLE_RATE as i32)
        .set_performance_mode(oboe::PerformanceMode::LowLatency)
        .set_sharing_mode(oboe::SharingMode::Shared)
}

struct PlaybackCallback(audio_playback::AudioPlaybackWriter);

impl oboe::AudioOutputCallback for PlaybackCallback {
    type FrameType = (f32, oboe::Stereo);

    fn on_audio_ready(
        &mut self,
        _: &mut dyn oboe::AudioOutputStreamSafe,
        output: &mut [(f32, f32)],
    ) -> oboe::DataCallbackResult {
        // Oboe exposes stereo tuples; copy through a fixed stack buffer without allocating.
        let mut samples = [0.0f32; 512];
        for frames in output.chunks_mut(samples.len() / CHANNELS) {
            let samples = &mut samples[..frames.len() * CHANNELS];
            self.0.write_output(samples);
            for (frame, samples) in frames.iter_mut().zip(samples.chunks_exact(CHANNELS)) {
                *frame = (samples[0], samples[1]);
            }
        }
        oboe::DataCallbackResult::Continue
    }

    fn on_error_after_close(
        &mut self,
        _: &mut dyn oboe::AudioOutputStreamSafe,
        error: oboe::Error,
    ) {
        log::trace!("Android low latency audio stream closed: {error}");
    }
}

impl AudioHandler {
    pub(super) fn try_start_android_low_latency(&mut self, format: &AudioFormat) -> bool {
        match self.start_android_low_latency(format) {
            Ok(()) => true,
            Err(error) => {
                hbb_common::throttled_log!(
                    std::time::Duration::from_secs(5),
                    warn,
                    "Android low latency audio unavailable; using default output: {error:#}"
                );
                false
            }
        }
    }

    fn start_android_low_latency(&mut self, format: &AudioFormat) -> ResultType<()> {
        let resampler =
            create_audio_resampler(format.sample_rate, SAMPLE_RATE, format.channels as _)?;
        self.audio_buffer.resize(SAMPLE_RATE as _, CHANNELS);
        let writer = audio_playback::AudioPlaybackWriter::new(
            audio_playback::AudioPlaybackConfig {
                sample_rate: SAMPLE_RATE,
                channels: CHANNELS,
            },
            self.audio_buffer.0.clone(),
            self.audio_buffer.3.clone(),
        )?;
        let status = writer.status.clone();
        let mut stream = output_builder()
            .set_callback(PlaybackCallback(writer))
            .open_stream()?;
        if stream.get_performance_mode() != oboe::PerformanceMode::LowLatency
            || stream.get_sample_rate() != SAMPLE_RATE as i32
        {
            bail!("requested 48 kHz low latency output was not granted");
        }
        let burst = stream.get_frames_per_burst();
        let requested_frames = burst
            .checked_mul(2)
            .filter(|frames| *frames > 0)
            .ok_or_else(|| anyhow!("invalid Android audio burst size: {burst}"))?;
        let frames = stream.set_buffer_size_in_frames(requested_frames)?;
        let capacity = stream.get_buffer_capacity_in_frames();
        let stream = AndroidOutputStream(RefCell::new(stream));
        cpal::traits::StreamTrait::play(&stream)?;
        self.sample_rate = (format.sample_rate, SAMPLE_RATE);
        self.device_channel = CHANNELS as _;
        self.audio_resampler = resampler;
        self.audio_stream = Some(Box::new(stream));
        self.playback_status = status;
        hbb_common::throttled_log!(std::time::Duration::from_secs(5), info,
            "Android low latency audio started: sample_rate={SAMPLE_RATE}, channels={CHANNELS}, frames_per_burst={burst}, buffer_frames={frames}, capacity_frames={capacity}");
        Ok(())
    }
}

struct AndroidOutputStream(RefCell<oboe::AudioStreamAsync<oboe::Output, PlaybackCallback>>);

impl cpal::traits::StreamTrait for AndroidOutputStream {
    fn play(&self) -> Result<(), cpal::PlayStreamError> {
        self.0
            .borrow_mut()
            .start()
            .map_err(|error| cpal::BackendSpecificError {
                description: error.to_string(),
            })
            .map_err(Into::into)
    }

    fn pause(&self) -> Result<(), cpal::PauseStreamError> {
        self.0
            .borrow_mut()
            .pause()
            .map_err(|error| cpal::BackendSpecificError {
                description: error.to_string(),
            })
            .map_err(Into::into)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn output_requests_low_latency_instead_of_default_performance() {
        assert_eq!(
            output_builder().get_performance_mode(),
            oboe::PerformanceMode::LowLatency
        );
    }

    #[test]
    fn output_uses_48_khz_and_leaves_buffer_capacity_to_the_device() {
        let builder = output_builder();
        assert_eq!(builder.get_sample_rate(), 48_000);
        assert_eq!(builder.get_buffer_capacity_in_frames(), 0);
    }

    #[test]
    fn unsupported_audio_allows_the_default_output_fallback() {
        let mut handler = AudioHandler::default();
        let format = AudioFormat {
            sample_rate: 0,
            channels: 2,
            ..Default::default()
        };
        assert!(!handler.try_start_android_low_latency(&format));
        assert!(handler.audio_stream.is_none());
    }
}
