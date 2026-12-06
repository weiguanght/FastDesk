use std::{
    sync::{Arc, Mutex, OnceLock},
    time::{Duration, Instant},
};

pub struct CaptureFrames {
    buffers: [Arc<Vec<u8>>; 2],
    latest: Option<usize>,
    available: bool,
    enabled: bool,
    updated: Instant,
}

impl CaptureFrames {
    pub fn new() -> Self {
        Self {
            buffers: std::array::from_fn(|_| Arc::new(Vec::new())),
            latest: None,
            available: false,
            enabled: false,
            updated: Instant::now(),
        }
    }

    pub fn set_enabled(&mut self, enabled: bool) {
        self.enabled = enabled;
        self.latest = None;
        self.available = false;
    }

    pub fn submit(&mut self, pixels: &[u8]) {
        if !self.enabled || pixels.is_empty() {
            return;
        }
        if self
            .latest
            .is_some_and(|i| self.buffers[i].as_slice() == pixels)
        {
            self.updated = Instant::now();
            return;
        }
        // The JNI caller still owns its ImageReader image here. Copy once into
        // a reusable buffer; a frame held by the encoder must never be overwritten.
        let Some(index) =
            (0..self.buffers.len()).find(|i| Arc::strong_count(&self.buffers[*i]) == 1)
        else {
            return;
        };
        let Some(buffer) = Arc::get_mut(&mut self.buffers[index]) else {
            return;
        };
        buffer.clear();
        buffer.extend_from_slice(pixels);
        self.latest = Some(index);
        self.available = true;
        self.updated = Instant::now();
    }

    pub fn take(&mut self) -> Option<Arc<Vec<u8>>> {
        if !self.enabled || !self.available {
            return None;
        }
        self.available = false;
        if self.updated.elapsed() > Duration::from_millis(100) {
            self.latest = None;
            return None;
        }
        self.latest.map(|i| Arc::clone(&self.buffers[i]))
    }
}

fn frames() -> &'static Mutex<CaptureFrames> {
    static FRAMES: OnceLock<Mutex<CaptureFrames>> = OnceLock::new();
    FRAMES.get_or_init(|| Mutex::new(CaptureFrames::new()))
}

pub fn set_enabled(enabled: bool) {
    frames().lock().unwrap().set_enabled(enabled);
}

pub fn submit(pixels: &[u8]) {
    frames().lock().unwrap().submit(pixels);
}

pub fn take() -> Option<Arc<Vec<u8>>> {
    frames().lock().unwrap().take()
}

#[cfg(test)]
mod tests {
    use super::CaptureFrames;

    #[test]
    fn newest_owned_frame_survives_producer_reuse() {
        let mut frames = CaptureFrames::new();
        frames.set_enabled(true);
        let mut source = vec![1; 16];
        frames.submit(&source);
        let first = frames.take().unwrap();
        source.fill(2);
        frames.submit(&source);
        source.fill(3);
        frames.submit(&source);
        assert_eq!(first.as_slice(), &[1; 16]);
        assert_eq!(frames.take().unwrap().as_slice(), &[3; 16]);
        assert!(frames.take().is_none());
    }

    #[test]
    fn static_images_do_not_produce_duplicate_frames() {
        let mut frames = CaptureFrames::new();
        frames.set_enabled(true);
        frames.submit(&[7; 16]);
        assert!(frames.take().is_some());
        frames.submit(&[7; 16]);
        assert!(frames.take().is_none());
        frames.submit(&[7; 32]);
        assert_eq!(frames.take().unwrap().len(), 32);
    }

    #[test]
    fn stop_discards_pending_frames_and_restart_accepts_same_image() {
        let mut frames = CaptureFrames::new();
        frames.set_enabled(true);
        frames.submit(&[9; 16]);
        frames.set_enabled(false);
        frames.submit(&[8; 16]);
        assert!(frames.take().is_none());
        frames.set_enabled(true);
        frames.submit(&[9; 16]);
        assert_eq!(frames.take().unwrap().as_slice(), &[9; 16]);
    }
}
