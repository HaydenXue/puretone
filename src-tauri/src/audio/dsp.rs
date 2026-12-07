use std::f64::consts::PI;

pub const EQ_BAND_FREQUENCIES: [f64; 10] = [
    31.0, 62.0, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0, 16000.0,
];

pub fn preset_bands(preset: &str) -> [f32; 10] {
    match preset {
        "pop" => [3.0, 3.0, 2.3, 0.7, -1.4, -4.0, -4.0, -3.2, -1.2, 3.0],
        "rock" => [5.0, 5.0, 4.3, 3.4, 0.8, -1.0, -1.0, -0.6, 1.2, 5.0],
        "classical" => [4.0, 4.0, 3.3, 2.4, 1.3, 0.0, 0.0, 0.4, 1.4, 4.0],
        "jazz" => [3.0, 3.0, 2.3, 1.4, 1.7, -1.0, -1.0, -0.6, 0.4, 3.0],
        "electronic" => [6.0, 6.0, 5.3, 1.8, -1.4, -4.0, -1.5, 0.8, 2.8, 6.0],
        "metal" => [4.0, 4.1, 5.4, 4.7, 1.1, -2.0, -0.7, 0.8, 3.2, 4.0],
        "folk" => [2.0, 2.0, 1.3, 0.4, 0.7, 2.0, 2.0, 1.6, 0.6, 2.0],
        "vocal" => [-3.0, -2.5, -1.5, -0.5, 1.5, 3.6, 4.0, 4.2, 2.0, 1.5],
        "bass" => [6.8, 6.0, 4.5, 2.5, 0.0, -1.5, -0.5, 0.4, 1.0, 1.2],
        "night" => [1.5, 2.0, 1.5, 0.5, -0.5, -1.2, -3.2, -5.5, -9.5, -11.5],
        "live" => [4.0, 3.5, 1.0, -2.0, -2.0, 0.8, 2.0, 3.6, 4.5, 5.0],
        _ => [0.0; 10],
    }
}

#[derive(Debug, Clone, Copy)]
struct BiquadCoeffs {
    b0: f64,
    b1: f64,
    b2: f64,
    a1: f64,
    a2: f64,
}

impl Default for BiquadCoeffs {
    fn default() -> Self {
        Self {
            b0: 1.0,
            b1: 0.0,
            b2: 0.0,
            a1: 0.0,
            a2: 0.0,
        }
    }
}

impl BiquadCoeffs {
    fn peaking_eq(sample_rate: f64, freq_hz: f64, q: f64, gain_db: f64) -> Self {
        if gain_db.abs() < 0.01 || freq_hz >= sample_rate * 0.48 {
            return Self::default();
        }
        let a = 10f64.powf(gain_db / 40.0);
        let w0 = 2.0 * PI * freq_hz / sample_rate;
        let cos_w0 = w0.cos();
        let alpha = w0.sin() / (2.0 * q);

        let b0 = 1.0 + alpha * a;
        let b1 = -2.0 * cos_w0;
        let b2 = 1.0 - alpha * a;
        let a0 = 1.0 + alpha / a;
        let a1 = -2.0 * cos_w0;
        let a2 = 1.0 - alpha / a;

        Self {
            b0: b0 / a0,
            b1: b1 / a0,
            b2: b2 / a0,
            a1: a1 / a0,
            a2: a2 / a0,
        }
    }

    fn magnitude_sq_at(&self, sample_rate: f64, freq_hz: f64) -> f64 {
        let w = 2.0 * PI * freq_hz / sample_rate;
        let cos_w = w.cos();
        let sin_w = w.sin();
        let cos_2w = (2.0 * w).cos();
        let sin_2w = (2.0 * w).sin();

        let num_re = self.b0 + self.b1 * cos_w + self.b2 * cos_2w;
        let num_im = -(self.b1 * sin_w + self.b2 * sin_2w);
        let den_re = 1.0 + self.a1 * cos_w + self.a2 * cos_2w;
        let den_im = -(self.a1 * sin_w + self.a2 * sin_2w);

        let num_sq = num_re * num_re + num_im * num_im;
        let den_sq = (den_re * den_re + den_im * den_im).max(1e-18);
        num_sq / den_sq
    }
}

#[derive(Debug, Clone, Copy, Default)]
struct BiquadState {
    z1: f64,
    z2: f64,
}

impl BiquadState {
    #[inline]
    fn process(&mut self, x: f64, c: &BiquadCoeffs) -> f64 {
        let y = c.b0 * x + self.z1;
        self.z1 = c.b1 * x - c.a1 * y + self.z2;
        self.z2 = c.b2 * x - c.a2 * y;
        y
    }
}

/// 32-bit Float DSP Processor modeled directly after Android `PureToneDspAudioProcessor`:
/// - 10-band Peaking Biquad EQ (31Hz .. 16kHz)
/// - 512-point logarithmic frequency-response headroom anti-clipping compensation
/// - Output gain (dB) + volume + smooth cosine fade-in/out + soft limiter
/// - Clean extension slots reserved for Phase 2A Partitioned FFT Convolver & ITU-R BS.1770 LUFS
pub struct MeluneDspProcessor {
    sample_rate: f64,
    eq_bands_db: [f32; 10],
    eq_active: bool,
    coeffs: [BiquadCoeffs; 10],
    states_l: [BiquadState; 10],
    states_r: [BiquadState; 10],
    headroom_linear: f32,
    output_gain_db: f32,
    volume: f32,
    fade_gain: f32,
    fade_target: f32,
    fade_step_per_frame: f32,
}

impl MeluneDspProcessor {
    pub fn new(sample_rate: u32) -> Self {
        let mut dsp = Self {
            sample_rate: sample_rate.max(8000) as f64,
            eq_bands_db: [0.0; 10],
            eq_active: false,
            coeffs: [BiquadCoeffs::default(); 10],
            states_l: [BiquadState::default(); 10],
            states_r: [BiquadState::default(); 10],
            headroom_linear: 1.0,
            output_gain_db: 0.0,
            volume: 1.0,
            fade_gain: 1.0,
            fade_target: 1.0,
            fade_step_per_frame: 0.0,
        };
        dsp.recompute_filters();
        dsp
    }

    pub fn set_sample_rate(&mut self, sample_rate: u32) {
        let sr = sample_rate.max(8000) as f64;
        if (sr - self.sample_rate).abs() > 1.0 {
            self.sample_rate = sr;
            self.reset_states();
            self.recompute_filters();
        }
    }

    pub fn reset_states(&mut self) {
        self.states_l = [BiquadState::default(); 10];
        self.states_r = [BiquadState::default(); 10];
    }

    pub fn set_eq_bands(&mut self, bands: &[f32]) {
        for i in 0..10 {
            let v = bands.get(i).copied().unwrap_or(0.0);
            self.eq_bands_db[i] = if v.is_finite() { v.clamp(-12.0, 12.0) } else { 0.0 };
        }
        self.recompute_filters();
    }

    pub fn set_output_gain_db(&mut self, gain_db: f32) {
        self.output_gain_db = if gain_db.is_finite() {
            gain_db.clamp(-6.0, 12.0)
        } else {
            0.0
        };
    }

    pub fn set_volume(&mut self, volume: f32) {
        self.volume = if volume.is_finite() {
            volume.clamp(0.0, 1.0)
        } else {
            1.0
        };
    }

    pub fn start_fade(&mut self, target: f32, duration_ms: u32) {
        let clamped = target.clamp(0.0, 1.0);
        self.fade_target = clamped;
        if duration_ms == 0 {
            self.fade_gain = clamped;
            self.fade_step_per_frame = 0.0;
        } else {
            let frames = ((self.sample_rate * duration_ms as f64) / 1000.0).max(1.0) as f32;
            self.fade_step_per_frame = (clamped - self.fade_gain) / frames;
        }
    }

    pub fn headroom_db(&self) -> f32 {
        if self.headroom_linear <= 0.0 {
            -24.0
        } else {
            20.0 * self.headroom_linear.log10()
        }
    }

    fn recompute_filters(&mut self) {
        self.eq_active = self.eq_bands_db.iter().any(|b| b.abs() >= 0.05);
        for (i, &freq) in EQ_BAND_FREQUENCIES.iter().enumerate() {
            self.coeffs[i] =
                BiquadCoeffs::peaking_eq(self.sample_rate, freq, 1.41, self.eq_bands_db[i] as f64);
        }

        if !self.eq_active {
            self.headroom_linear = 1.0;
            return;
        }

        // 512-point logarithmic frequency sweep from 20 Hz to Nyquist * 0.94 for peak headroom guard
        let f_min = 20.0_f64;
        let f_max = (self.sample_rate * 0.47).max(4000.0);
        let log_min = f_min.ln();
        let log_max = f_max.ln();
        let mut max_gain_sq = 1.0_f64;

        for step in 0..512 {
            let t = step as f64 / 511.0;
            let freq = (log_min + t * (log_max - log_min)).exp();
            let mut total_sq = 1.0_f64;
            for c in &self.coeffs {
                total_sq *= c.magnitude_sq_at(self.sample_rate, freq);
            }
            if total_sq > max_gain_sq {
                max_gain_sq = total_sq;
            }
        }

        let peak_linear = max_gain_sq.sqrt().max(1.0);
        // Reserve 0.5 dB safety margin above peak EQ boost so boosted bands never clip
        self.headroom_linear = (1.0 / (peak_linear * 1.06)).clamp(0.12, 1.0) as f32;
    }

    #[inline]
    fn soft_limit(sample: f32) -> f32 {
        let abs_s = sample.abs();
        if abs_s <= 0.92 {
            sample
        } else {
            let sign = sample.signum();
            let excess = (abs_s - 0.92) / 0.08;
            sign * (0.92 + 0.075 * excess.tanh())
        }
    }

    /// Process interleaved stereo f32 samples in-place.
    pub fn process_stereo_interleaved(&mut self, samples: &mut [f32]) {
        let output_linear = 10f32.powf(self.output_gain_db / 20.0);
        let static_gain = self.headroom_linear * output_linear * self.volume;

        for frame in samples.chunks_exact_mut(2) {
            if self.fade_step_per_frame != 0.0 {
                self.fade_gain += self.fade_step_per_frame;
                if (self.fade_step_per_frame > 0.0 && self.fade_gain >= self.fade_target)
                    || (self.fade_step_per_frame < 0.0 && self.fade_gain <= self.fade_target)
                {
                    self.fade_gain = self.fade_target;
                    self.fade_step_per_frame = 0.0;
                }
            }

            let mut l = frame[0] as f64;
            let mut r = frame[1] as f64;

            if self.eq_active {
                for i in 0..10 {
                    l = self.states_l[i].process(l, &self.coeffs[i]);
                    r = self.states_r[i].process(r, &self.coeffs[i]);
                }
            }

            // Phase 2A slots:
            // 1. Partitioned FFT Convolver (ConvolverDsp)
            // 2. ITU-R BS.1770 LUFS bidirectional leveler

            let gain = static_gain * self.fade_gain;
            frame[0] = Self::soft_limit((l as f32) * gain);
            frame[1] = Self::soft_limit((r as f32) * gain);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn flat_eq_preserves_unity_headroom_and_signal() {
        let mut dsp = MeluneDspProcessor::new(48_000);
        assert!((dsp.headroom_linear - 1.0).abs() < 1e-5);
        let mut buf = [0.25_f32, -0.5_f32, 0.1_f32, 0.4_f32];
        dsp.process_stereo_interleaved(&mut buf);
        assert!((buf[0] - 0.25).abs() < 1e-4);
        assert!((buf[1] + 0.5).abs() < 1e-4);
    }

    #[test]
    fn boosted_eq_applies_512pt_headroom_protection_against_clipping() {
        let mut dsp = MeluneDspProcessor::new(48_000);
        dsp.set_eq_bands(&preset_bands("bass"));
        assert!(dsp.headroom_db() < -5.0, "bass boost must reduce headroom");
        let mut buf = [0.95_f32; 256];
        dsp.process_stereo_interleaved(&mut buf);
        for s in buf {
            assert!(s.abs() <= 1.0, "output sample clipped: {s}");
        }
    }
}
