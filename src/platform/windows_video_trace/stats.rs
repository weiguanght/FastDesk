pub struct Samples {
    buckets: [u32; 513],
    count: u64,
    total: u128,
    maximum: u64,
    queue_max: Option<usize>,
}

#[derive(Debug)]
pub struct Report {
    pub count: u64,
    pub avg_us: u128,
    pub max_us: u64,
    pub p95_upper_us: u64,
    pub p99_upper_us: u64,
    pub queue_max: Option<usize>,
}

impl Default for Samples {
    fn default() -> Self {
        Self {
            buckets: [0; 513],
            count: 0,
            total: 0,
            maximum: 0,
            queue_max: None,
        }
    }
}

impl Samples {
    pub fn add(&mut self, us: u64, queue: Option<usize>) {
        let bucket = if us < 256_000 {
            us / 1_000
        } else {
            256 + (us - 256_000) / 8_000
        };
        self.buckets[bucket.min(512) as usize] += 1;
        self.count += 1;
        self.total += us as u128;
        self.maximum = self.maximum.max(us);
        if let Some(queue) = queue {
            self.queue_max = Some(self.queue_max.unwrap_or(0).max(queue));
        }
    }

    pub fn report(&self) -> Option<Report> {
        (self.count > 0).then(|| Report {
            count: self.count,
            avg_us: self.total / self.count as u128,
            max_us: self.maximum,
            p95_upper_us: self.percentile_upper(95),
            p99_upper_us: self.percentile_upper(99),
            queue_max: self.queue_max,
        })
    }

    fn percentile_upper(&self, percentile: u64) -> u64 {
        let target = (self.count * percentile + 99) / 100;
        let mut count = 0;
        for (bucket, samples) in self.buckets.iter().enumerate() {
            count += *samples as u64;
            if count >= target {
                return match bucket {
                    0..=255 => (bucket as u64 + 1) * 1_000,
                    256..=511 => 256_000 + (bucket as u64 - 255) * 8_000,
                    _ => self.maximum,
                };
            }
        }
        self.maximum
    }
}

#[cfg(test)]
mod tests {
    use super::Samples;

    #[test]
    fn reports_window_percentiles_and_queue_depth() {
        let mut samples = Samples::default();
        for ms in 0..100 {
            samples.add(ms * 1_000, Some((ms % 18) as usize));
        }
        let report = samples.report().unwrap();
        assert_eq!(
            (report.count, report.avg_us, report.max_us),
            (100, 49_500, 99_000)
        );
        assert_eq!((report.p95_upper_us, report.p99_upper_us), (95_000, 99_000));
        assert_eq!(report.queue_max, Some(17));
    }

    #[test]
    fn preserves_long_tail_in_overflow_bucket() {
        let mut samples = Samples::default();
        for _ in 0..98 {
            samples.add(10_000, None);
        }
        samples.add(2_500_000, None);
        samples.add(3_000_000, None);
        let report = samples.report().unwrap();
        assert_eq!(report.p95_upper_us, 11_000);
        assert_eq!(report.p99_upper_us, 3_000_000);
        assert_eq!(report.max_us, 3_000_000);
    }

    #[test]
    fn empty_or_reset_window_has_no_stale_measurements() {
        let mut samples = Samples::default();
        assert!(samples.report().is_none());
        samples.add(42, Some(120));
        samples = Samples::default();
        assert!(samples.report().is_none());
        samples.add(5, None);
        let report = samples.report().unwrap();
        assert_eq!(report.count, 1);
        assert_eq!(report.max_us, 5);
        assert_eq!(report.queue_max, None);
    }
}
