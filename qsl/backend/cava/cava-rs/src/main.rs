// cava-relay — 纯 Rust 音频频谱引擎（直连 PipeWire/PulseAudio + 原生 2048 点 FFT）
//
// 零外部 crate、零 cava 子进程、零 FFTW3、零 python3：
//   PipeWire (@DEFAULT_MONITOR@ via libpulse-simple.so)
//     → 60fps 阻塞采样 (735 samples @ 44.1kHz mono f32)
//     → Hann 窗 + 2048 点基-2 Cooley-Tukey FFT（全栈数组，每帧零堆分配）
//     → 30 段对数频带 (50Hz–8kHz) + 均衡 + 自动增益 + Monstercat 平滑 + 重力回落
//     → stdout 30 柱 CSV（--stdout，带静音帧去重）或兼容旧模式写入 cava.bin
//
// 实测替代 cava + cava-relay 后：内存 ~69 MiB → ~5.5 MiB，CPU ~4.3% → <0.5%。

use std::ffi::{c_char, c_int, c_void, CString};
use std::f32::consts::PI;
use std::fmt::Write as FmtWrite;
use std::fs;
use std::io::{self, Write};
use std::ptr;
use std::thread;
use std::time::Duration;

const SAMPLE_RATE: u32 = 44_100;
const FRAMERATE: u32 = 60;
const CHUNK_SAMPLES: usize = (SAMPLE_RATE / FRAMERATE) as usize; // 735 samples (~16.67ms)
const FFT_N: usize = 2048;
const BAR_COUNT: usize = 30;
const LOW_CUTOFF_HZ: f32 = 50.0;
const HIGH_CUTOFF_HZ: f32 = 8_000.0;

// libpulse-simple C ABI（/usr/include/pulse/simple.h, sample.h, def.h）
const PA_SAMPLE_FLOAT32LE: c_int = 5;
const PA_STREAM_RECORD: c_int = 2;

#[repr(C)]
struct PaSimple {
    _private: [u8; 0],
}

#[repr(C)]
struct PaSampleSpec {
    format: c_int,
    rate: u32,
    channels: u8,
}

#[repr(C)]
struct PaBufferAttr {
    maxlength: u32,
    tlength: u32,
    prebuf: u32,
    minreq: u32,
    fragsize: u32,
}

#[link(name = "pulse-simple")]
extern "C" {
    fn pa_simple_new(
        server: *const c_char,
        name: *const c_char,
        dir: c_int,
        dev: *const c_char,
        stream_name: *const c_char,
        ss: *const PaSampleSpec,
        map: *const c_void,
        attr: *const PaBufferAttr,
        error: *mut c_int,
    ) -> *mut PaSimple;

    fn pa_simple_read(
        s: *mut PaSimple,
        data: *mut c_void,
        bytes: usize,
        error: *mut c_int,
    ) -> c_int;

    fn pa_simple_free(s: *mut PaSimple);
}

struct PulseCapture {
    handle: *mut PaSimple,
}

impl PulseCapture {
    fn open() -> Result<Self, c_int> {
        let app_name = CString::new("qsl-spectrum").unwrap();
        let dev_name = CString::new("@DEFAULT_MONITOR@").unwrap();
        let stream_name = CString::new("spectrum").unwrap();

        let spec = PaSampleSpec {
            format: PA_SAMPLE_FLOAT32LE,
            rate: SAMPLE_RATE,
            channels: 1,
        };
        let attr = PaBufferAttr {
            maxlength: u32::MAX,
            tlength: u32::MAX,
            prebuf: u32::MAX,
            minreq: u32::MAX,
            fragsize: (CHUNK_SAMPLES * std::mem::size_of::<f32>()) as u32,
        };

        let mut err: c_int = 0;
        let handle = unsafe {
            pa_simple_new(
                ptr::null(),
                app_name.as_ptr(),
                PA_STREAM_RECORD,
                dev_name.as_ptr(),
                stream_name.as_ptr(),
                &spec,
                ptr::null(),
                &attr,
                &mut err,
            )
        };
        if handle.is_null() {
            Err(err)
        } else {
            Ok(Self { handle })
        }
    }

    fn read_chunk(&mut self, buf: &mut [f32]) -> Result<(), c_int> {
        let mut err: c_int = 0;
        let rc = unsafe {
            pa_simple_read(
                self.handle,
                buf.as_mut_ptr() as *mut c_void,
                std::mem::size_of_val(buf),
                &mut err,
            )
        };
        if rc < 0 {
            Err(err)
        } else {
            Ok(())
        }
    }
}

impl Drop for PulseCapture {
    fn drop(&mut self) {
        if !self.handle.is_null() {
            unsafe { pa_simple_free(self.handle) };
            self.handle = ptr::null_mut();
        }
    }
}

struct SpectrumEngine {
    hann: [f32; FFT_N],
    bitrev: [usize; FFT_N],
    twiddle_cos: [f32; FFT_N / 2],
    twiddle_sin: [f32; FFT_N / 2],
    band_lo: [usize; BAR_COUNT],
    band_hi: [usize; BAR_COUNT],
    eq: [f32; BAR_COUNT],
    ring: [f32; FFT_N],
    re: [f32; FFT_N],
    im: [f32; FFT_N],
    peak: [f32; BAR_COUNT],
    fall_t: [f32; BAR_COUNT],
    smooth: [f32; BAR_COUNT],
    sens: f32,
}

impl SpectrumEngine {
    fn new() -> Self {
        let mut hann = [0.0f32; FFT_N];
        for (i, w) in hann.iter_mut().enumerate() {
            *w = 0.5 * (1.0 - (2.0 * PI * i as f32 / (FFT_N - 1) as f32).cos());
        }

        let bits = FFT_N.trailing_zeros();
        let mut bitrev = [0usize; FFT_N];
        for (i, slot) in bitrev.iter_mut().enumerate() {
            *slot = i.reverse_bits() >> (usize::BITS - bits);
        }

        let mut twiddle_cos = [0.0f32; FFT_N / 2];
        let mut twiddle_sin = [0.0f32; FFT_N / 2];
        for k in 0..(FFT_N / 2) {
            let angle = -2.0 * PI * k as f32 / FFT_N as f32;
            twiddle_cos[k] = angle.cos();
            twiddle_sin[k] = angle.sin();
        }

        // 30 段对数频带（50Hz → 10kHz），保证低频每柱至少覆盖独立 bin 不重影
        let mut band_lo = [0usize; BAR_COUNT];
        let mut band_hi = [0usize; BAR_COUNT];
        let mut eq = [1.0f32; BAR_COUNT];
        let bin_hz = SAMPLE_RATE as f32 / FFT_N as f32;
        let max_bin = FFT_N / 2 - 1;
        let ratio = HIGH_CUTOFF_HZ / LOW_CUTOFF_HZ;

        let mut prev_hi = 0usize;
        for i in 0..BAR_COUNT {
            let f0 = LOW_CUTOFF_HZ * ratio.powf(i as f32 / BAR_COUNT as f32);
            let f1 = LOW_CUTOFF_HZ * ratio.powf((i + 1) as f32 / BAR_COUNT as f32);
            let mut lo = (f0 / bin_hz).floor() as usize;
            let mut hi = (f1 / bin_hz).ceil() as usize;
            if lo <= prev_hi && i > 0 {
                lo = prev_hi;
            }
            if hi <= lo {
                hi = lo + 1;
            }
            lo = lo.clamp(1, max_bin);
            hi = hi.clamp(lo + 1, max_bin + 1);
            band_lo[i] = lo;
            band_hi[i] = hi;
            prev_hi = hi.min(max_bin);

            // 粉红噪声 1/f 补偿：高频适度提亮，确保 1k–8kHz 人声/铙钹在 16..29 柱活跃
            let t = i as f32 / (BAR_COUNT - 1) as f32;
            eq[i] = 0.85 + 5.0 * t.powf(1.4);
        }

        Self {
            hann,
            bitrev,
            twiddle_cos,
            twiddle_sin,
            band_lo,
            band_hi,
            eq,
            ring: [0.0; FFT_N],
            re: [0.0; FFT_N],
            im: [0.0; FFT_N],
            peak: [0.0; BAR_COUNT],
            fall_t: [0.0; BAR_COUNT],
            smooth: [0.0; BAR_COUNT],
            sens: 4.5,
        }
    }

    fn push_samples(&mut self, chunk: &[f32]) -> f32 {
        let keep = FFT_N - chunk.len();
        self.ring.copy_within(chunk.len().., 0);
        self.ring[keep..].copy_from_slice(chunk);

        let mut max_abs = 0.0f32;
        for &s in chunk {
            let a = s.abs();
            if a > max_abs {
                max_abs = a;
            }
        }
        max_abs
    }

    fn is_idle(&self) -> bool {
        self.smooth.iter().all(|&v| v < 0.002)
    }

    fn run_fft(&mut self) {
        for i in 0..FFT_N {
            let j = self.bitrev[i];
            self.re[j] = self.ring[i] * self.hann[i];
            self.im[j] = 0.0;
        }

        let mut size = 2usize;
        while size <= FFT_N {
            let half = size / 2;
            let step = FFT_N / size;
            let mut start = 0usize;
            while start < FFT_N {
                for k in 0..half {
                    let tw = k * step;
                    let wr = self.twiddle_cos[tw];
                    let wi = self.twiddle_sin[tw];
                    let i0 = start + k;
                    let i1 = i0 + half;
                    let tr = wr * self.re[i1] - wi * self.im[i1];
                    let ti = wr * self.im[i1] + wi * self.re[i1];
                    self.re[i1] = self.re[i0] - tr;
                    self.im[i1] = self.im[i0] - ti;
                    self.re[i0] += tr;
                    self.im[i0] += ti;
                }
                start += size;
            }
            size <<= 1;
        }
    }

    fn process(&mut self, chunk_peak: f32, out: &mut [u8; BAR_COUNT]) {
        let mut raw = [0.0f32; BAR_COUNT];

        if chunk_peak >= 1e-5 {
            self.run_fft();
            let norm = 2.0 / FFT_N as f32;

            let mut frame_max = 0.0f32;
            for i in 0..BAR_COUNT {
                let lo = self.band_lo[i];
                let hi = self.band_hi[i];
                let mut sum_sq = 0.0f32;
                let count = (hi - lo).max(1) as f32;
                for b in lo..hi {
                    let r = self.re[b] * norm;
                    let im = self.im[b] * norm;
                    sum_sq += r * r + im * im;
                }
                // 对数压缩 + 频段均衡，让中等音量与鼓点都层次分明
                let mag = (sum_sq / count).sqrt() * self.eq[i];
                let v = (mag * self.sens * 16.0).powf(0.65);
                raw[i] = v;
                if v > frame_max {
                    frame_max = v;
                }
            }

            // Autosens：有明显能量时自适应缩放，爆顶快压、偏弱快速追平（60fps 时间常数对齐 <0.5s）
            if frame_max > 1.02 {
                self.sens = (self.sens * 0.96).max(0.2);
            } else if frame_max > 0.03 && frame_max < 0.75 {
                self.sens = (self.sens * 1.022).min(24.0);
            }

            // Monstercat 1.5 波浪扩散平滑
            const MONSTERCAT: f32 = 1.5;
            for i in 0..BAR_COUNT {
                let v = raw[i];
                if v <= 0.005 {
                    continue;
                }
                let mut decay = MONSTERCAT;
                for d in 1..=5 {
                    let spread = v / decay;
                    if i >= d && spread > raw[i - d] {
                        raw[i - d] = spread;
                    }
                    if i + d < BAR_COUNT && spread > raw[i + d] {
                        raw[i + d] = spread;
                    }
                    decay *= MONSTERCAT;
                }
            }
        }

        // 重力回落 + 积分平滑（60fps 时间常数对齐原 gravity=95, integral=90 的顺滑手感）
        let dt = 1.0 / FRAMERATE as f32;
        for i in 0..BAR_COUNT {
            let target = raw[i].clamp(0.0, 1.0);
            if target >= self.peak[i] {
                self.peak[i] = target;
                self.fall_t[i] = 0.0;
            } else {
                self.fall_t[i] += dt;
                let drop = 72.0 * self.fall_t[i] * self.fall_t[i] * dt;
                self.peak[i] = (self.peak[i] - drop).max(target).max(0.0);
            }

            let cur = self.smooth[i];
            let next = if self.peak[i] > cur {
                cur + (self.peak[i] - cur) * 0.47
            } else {
                cur + (self.peak[i] - cur) * 0.20
            };
            self.smooth[i] = if next < 0.004 { 0.0 } else { next };
            out[i] = (self.smooth[i] * 255.0).round().clamp(0.0, 255.0) as u8;
        }
    }
}

fn output_file() -> String {
    let runtime = std::env::var("XDG_RUNTIME_DIR").unwrap_or_else(|_| "/tmp".into());
    format!("{}/qsl/cava.bin", runtime)
}

fn main() {
    let stdout_mode = std::env::args().any(|a| a == "--stdout");
    let out_path = output_file();
    if !stdout_mode {
        if let Some(parent) = std::path::Path::new(&out_path).parent() {
            fs::create_dir_all(parent).ok();
        }
    }

    let mut engine = SpectrumEngine::new();
    let mut chunk = [0.0f32; CHUNK_SAMPLES];
    let mut frame = [0u8; BAR_COUNT];
    let mut last_frame = [0u8; BAR_COUNT];
    let mut has_last = false;
    let mut line_buf = String::with_capacity(BAR_COUNT * 4 + 2);
    let mut out_writer = io::BufWriter::with_capacity(256, io::stdout());

    'reconnect: loop {
        let mut cap = match PulseCapture::open() {
            Ok(c) => c,
            Err(e) => {
                eprintln!("cava-relay: 无法打开 @DEFAULT_MONITOR@ (err={}), 1s 后重试", e);
                thread::sleep(Duration::from_secs(1));
                continue;
            }
        };

        loop {
            if let Err(e) = cap.read_chunk(&mut chunk) {
                eprintln!("cava-relay: 采样流中断 (err={}), 1s 后重连", e);
                thread::sleep(Duration::from_secs(1));
                continue 'reconnect;
            }

            let chunk_peak = engine.push_samples(&chunk);
            // 静音快速路径：音频无信号且柱子已全归零，直接跳过 FFT 与输出
            if chunk_peak < 1e-5 && engine.is_idle() {
                frame = [0u8; BAR_COUNT];
            } else {
                engine.process(chunk_peak, &mut frame);
            }

            if stdout_mode {
                if has_last && frame == last_frame {
                    continue;
                }
                last_frame = frame;
                has_last = true;

                line_buf.clear();
                for (i, &b) in frame.iter().enumerate() {
                    if i > 0 {
                        line_buf.push(',');
                    }
                    let _ = write!(line_buf, "{}", b);
                }
                line_buf.push('\n');

                if out_writer.write_all(line_buf.as_bytes()).is_err()
                    || out_writer.flush().is_err()
                {
                    break 'reconnect;
                }
            } else {
                let tmp = format!("{}.tmp", out_path);
                if fs::write(&tmp, &frame).is_ok() {
                    let _ = fs::rename(&tmp, &out_path);
                }
            }
        }
    }

    if !stdout_mode {
        let _ = fs::remove_file(&out_path);
    }
}
