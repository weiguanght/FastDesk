use std::{
    sync::{Mutex, OnceLock},
    time::{Duration, Instant},
};

mod stats;

#[derive(Clone, Copy)]
pub enum Stage {
    Capture,
    Convert,
    Encode,
    Enqueue,
    ServerQueue,
    Send,
    Decode,
    UiHandoff,
}

impl Stage {
    fn name(self) -> &'static str {
        match self {
            Self::Capture => "capture",
            Self::Convert => "convert",
            Self::Encode => "encode",
            Self::Enqueue => "enqueue",
            Self::ServerQueue => "server_queue_wait",
            Self::Send => "socket_send",
            Self::Decode => "decode_convert",
            Self::UiHandoff => "ui_handoff",
        }
    }
}

pub fn enabled() -> bool {
    static ENABLED: OnceLock<bool> = OnceLock::new();
    *ENABLED.get_or_init(|| std::env::var_os("FASTDESK_VIDEO_TRACE").is_some_and(|v| v == "1"))
}

pub struct Timer {
    stage: Stage,
    started: Option<Instant>,
}

impl Timer {
    pub fn new(stage: Stage) -> Self {
        Self {
            stage,
            started: enabled().then(Instant::now),
        }
    }

    pub fn finish(&mut self) {
        if let Some(started) = self.started.take() {
            record(self.stage, started.elapsed(), None);
        }
    }

    pub fn finish_with_queue(&mut self, queue: impl FnOnce() -> usize) {
        if let Some(started) = self.started.take() {
            record(self.stage, started.elapsed(), Some(queue()));
        }
    }
}

impl Drop for Timer {
    fn drop(&mut self) {
        self.finish();
    }
}

pub fn server_queue_wait(started: Instant) {
    if enabled() {
        record(Stage::ServerQueue, started.elapsed(), None);
    }
}

fn record(stage: Stage, duration: Duration, queue: Option<usize>) {
    struct Window {
        since: Instant,
        samples: stats::Samples,
    }
    static WINDOWS: OnceLock<Mutex<[Window; 8]>> = OnceLock::new();
    let windows = WINDOWS.get_or_init(|| {
        Mutex::new(std::array::from_fn(|_| Window {
            since: Instant::now(),
            samples: stats::Samples::default(),
        }))
    });
    let report = {
        let mut windows = windows.lock().unwrap();
        let window = &mut windows[stage as usize];
        window
            .samples
            .add(duration.as_micros().min(u64::MAX as u128) as u64, queue);
        let elapsed = window.since.elapsed();
        if elapsed < Duration::from_secs(2) {
            return;
        }
        let report = window.samples.report().map(|r| (r, elapsed.as_millis()));
        window.samples = stats::Samples::default();
        window.since = Instant::now();
        report
    };
    if let Some((r, window_ms)) = report {
        hbb_common::log::info!("video_trace_windows stage={} samples={} avg_us={} p95_upper_us={} p99_upper_us={} max_us={} queue_max={:?} window_ms={}",
            stage.name(), r.count, r.avg_us, r.p95_upper_us, r.p99_upper_us, r.max_us, r.queue_max, window_ms);
    }
}
