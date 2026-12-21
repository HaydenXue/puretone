use std::sync::Arc;

use serde::Serialize;

use super::decoder::resolve_output_device;
use super::mixer::{
    open_persistent_output_stream, open_persistent_output_stream_with_rate, MixerSharedState,
    PersistentAudioOutput,
};

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ExclusiveAudioStatus {
    pub requested: bool,
    pub active: bool,
    pub mode: String,
    pub device_name: String,
    pub sample_rate: u32,
    pub bit_depth: u16,
    pub is_usb_device: bool,
    pub dsp_bypassed: bool,
    pub fallback_reason: Option<String>,
}

impl Default for ExclusiveAudioStatus {
    fn default() -> Self {
        Self {
            requested: false,
            active: false,
            mode: "shared".to_string(),
            device_name: "默认输出设备".to_string(),
            sample_rate: 48_000,
            bit_depth: 32,
            is_usb_device: false,
            dsp_bypassed: false,
            fallback_reason: None,
        }
    }
}

pub fn looks_like_usb_dac_name(name: &str) -> bool {
    let lower = name.to_lowercase();
    const KEYWORDS: &[&str] = &[
        "usb",
        "dac",
        "xmos",
        "fiio",
        "ifi",
        "moondrop",
        "shanling",
        "hiby",
        "smsl",
        "topping",
        "chord",
        "cayin",
        "questyle",
        "schiit",
        "audioquest",
        "dragonfly",
        "cx31993",
        "cs43131",
        "cs43198",
        "es9038",
        "es9039",
        "es9281",
        "ak4493",
        "alc5686",
        "kt02h20",
        "type-c",
        "dongle",
        "小尾巴",
        "解码",
    ];
    KEYWORDS.iter().any(|kw| lower.contains(kw))
}

pub fn build_candidate_sample_rates(desired: Option<u32>) -> Vec<u32> {
    let mut rates = Vec::with_capacity(8);
    if let Some(sr) = desired.filter(|&r| r >= 8_000 && r <= 768_000) {
        rates.push(sr);
    }
    for &sr in &[48_000_u32, 44_100, 96_000, 88_200, 192_000, 176_400, 384_000] {
        if !rates.contains(&sr) {
            rates.push(sr);
        }
    }
    rates
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ExclusivePcmEncoding {
    Pcm24In32,
    Pcm32Int,
    Pcm24Packed,
    Float32,
    Pcm16Int,
}

impl ExclusivePcmEncoding {
    pub fn bit_depth(self) -> u16 {
        match self {
            Self::Pcm24In32 | Self::Pcm24Packed => 24,
            Self::Pcm32Int | Self::Float32 => 32,
            Self::Pcm16Int => 16,
        }
    }

    pub fn bytes_per_sample(self) -> usize {
        match self {
            Self::Pcm24In32 | Self::Pcm32Int | Self::Float32 => 4,
            Self::Pcm24Packed => 3,
            Self::Pcm16Int => 2,
        }
    }
}

/// Bit-accurate stereo f32 -> hardware PCM packer shared by WASAPI exclusive & tests.
pub fn pack_stereo_f32_to_pcm(stereo: &[f32], frames: usize, enc: ExclusivePcmEncoding, dst: &mut [u8]) {
    let bps = enc.bytes_per_sample();
    let needed_bytes = frames * 2 * bps;
    if dst.len() < needed_bytes || stereo.len() < frames * 2 {
        return;
    }
    match enc {
        ExclusivePcmEncoding::Float32 => {
            for i in 0..(frames * 2) {
                let s = if stereo[i].is_finite() {
                    stereo[i].clamp(-1.0, 1.0)
                } else {
                    0.0
                };
                dst[i * 4..i * 4 + 4].copy_from_slice(&s.to_le_bytes());
            }
        }
        ExclusivePcmEncoding::Pcm32Int => {
            for i in 0..(frames * 2) {
                let s = if stereo[i].is_finite() {
                    stereo[i].clamp(-1.0, 1.0) as f64
                } else {
                    0.0
                };
                let q = (s * 2_147_483_647.0).round().clamp(-2_147_483_648.0, 2_147_483_647.0) as i32;
                dst[i * 4..i * 4 + 4].copy_from_slice(&q.to_le_bytes());
            }
        }
        ExclusivePcmEncoding::Pcm24In32 => {
            for i in 0..(frames * 2) {
                let s = if stereo[i].is_finite() {
                    stereo[i].clamp(-1.0, 1.0) as f64
                } else {
                    0.0
                };
                let q24 = (s * 8_388_607.0).round().clamp(-8_388_608.0, 8_388_607.0) as i32;
                let shifted = q24 << 8;
                dst[i * 4..i * 4 + 4].copy_from_slice(&shifted.to_le_bytes());
            }
        }
        ExclusivePcmEncoding::Pcm24Packed => {
            for i in 0..(frames * 2) {
                let s = if stereo[i].is_finite() {
                    stereo[i].clamp(-1.0, 1.0) as f64
                } else {
                    0.0
                };
                let q24 = (s * 8_388_607.0).round().clamp(-8_388_608.0, 8_388_607.0) as i32;
                let le = q24.to_le_bytes();
                dst[i * 3] = le[0];
                dst[i * 3 + 1] = le[1];
                dst[i * 3 + 2] = le[2];
            }
        }
        ExclusivePcmEncoding::Pcm16Int => {
            for i in 0..(frames * 2) {
                let s = if stereo[i].is_finite() {
                    stereo[i].clamp(-1.0, 1.0) as f64
                } else {
                    0.0
                };
                let q16 = (s * 32_767.0).round().clamp(-32_768.0, 32_767.0) as i16;
                dst[i * 2..i * 2 + 2].copy_from_slice(&q16.to_le_bytes());
            }
        }
    }
}

pub enum DesktopOutputHandle {
    Shared(PersistentAudioOutput),
    #[cfg(target_os = "windows")]
    WasapiExclusive(win_wasapi::WasapiExclusiveOutput),
    #[cfg(target_os = "macos")]
    CoreAudioExclusive(mac_coreaudio::CoreAudioExclusiveOutput),
}

impl DesktopOutputHandle {
    pub fn sample_rate(&self) -> u32 {
        match self {
            Self::Shared(o) => o.sample_rate,
            #[cfg(target_os = "windows")]
            Self::WasapiExclusive(o) => o.sample_rate,
            #[cfg(target_os = "macos")]
            Self::CoreAudioExclusive(o) => o.output.sample_rate,
        }
    }

    pub fn bit_depth(&self) -> u16 {
        match self {
            Self::Shared(o) => o.bit_depth,
            #[cfg(target_os = "windows")]
            Self::WasapiExclusive(o) => o.bit_depth,
            #[cfg(target_os = "macos")]
            Self::CoreAudioExclusive(o) => o.output.bit_depth,
        }
    }

    pub fn device_name(&self) -> &str {
        match self {
            Self::Shared(o) => &o.device_name,
            #[cfg(target_os = "windows")]
            Self::WasapiExclusive(o) => &o.device_name,
            #[cfg(target_os = "macos")]
            Self::CoreAudioExclusive(o) => &o.output.device_name,
        }
    }

    pub fn is_exclusive(&self) -> bool {
        !matches!(self, Self::Shared(_))
    }

    pub fn mode_str(&self) -> &'static str {
        match self {
            Self::Shared(_) => "shared",
            #[cfg(target_os = "windows")]
            Self::WasapiExclusive(_) => "wasapi-exclusive",
            #[cfg(target_os = "macos")]
            Self::CoreAudioExclusive(_) => "coreaudio-hog",
        }
    }

    pub fn is_usb_device(&self) -> bool {
        match self {
            Self::Shared(o) => looks_like_usb_dac_name(&o.device_name),
            #[cfg(target_os = "windows")]
            Self::WasapiExclusive(o) => o.is_usb_device,
            #[cfg(target_os = "macos")]
            Self::CoreAudioExclusive(o) => o.is_usb_device,
        }
    }

    pub fn to_status(&self, requested: bool, fallback_reason: Option<String>) -> ExclusiveAudioStatus {
        let active = self.is_exclusive();
        ExclusiveAudioStatus {
            requested,
            active,
            mode: self.mode_str().to_string(),
            device_name: self.device_name().to_string(),
            sample_rate: self.sample_rate(),
            bit_depth: self.bit_depth(),
            is_usb_device: self.is_usb_device(),
            dsp_bypassed: active,
            fallback_reason,
        }
    }
}

/// Opens either a true OS-level exclusive audio stream (WASAPI Exclusive on Windows / CoreAudio Hog
/// Mode on macOS) or falls back gracefully to a persistent shared cpal stream without ever leaving
/// playback muted or broken.
pub fn open_desktop_output_stream(
    preferred_device: Option<&str>,
    exclusive_requested: bool,
    desired_sample_rate: Option<u32>,
    shared: Arc<MixerSharedState>,
) -> Result<(DesktopOutputHandle, ExclusiveAudioStatus), String> {
    if exclusive_requested {
        #[cfg(target_os = "windows")]
        {
            shared
                .bit_perfect_bypass
                .store(true, std::sync::atomic::Ordering::Release);
            match win_wasapi::open_wasapi_exclusive_stream(
                preferred_device,
                desired_sample_rate,
                shared.clone(),
            ) {
                Ok(out) => {
                    let handle = DesktopOutputHandle::WasapiExclusive(out);
                    let status = handle.to_status(true, None);
                    return Ok((handle, status));
                }
                Err(reason) => {
                    eprintln!("[MELUNE Audio] WASAPI exclusive fallback to shared: {reason}");
                    shared
                        .bit_perfect_bypass
                        .store(false, std::sync::atomic::Ordering::Release);
                    let dev = resolve_output_device(preferred_device)?;
                    let fallback = open_persistent_output_stream(&dev, shared)?;
                    let handle = DesktopOutputHandle::Shared(fallback);
                    let status = handle.to_status(true, Some(reason));
                    return Ok((handle, status));
                }
            }
        }
        #[cfg(target_os = "macos")]
        {
            shared
                .bit_perfect_bypass
                .store(true, std::sync::atomic::Ordering::Release);
            match mac_coreaudio::open_coreaudio_exclusive_stream(
                preferred_device,
                desired_sample_rate,
                shared.clone(),
            ) {
                Ok(out) => {
                    let handle = DesktopOutputHandle::CoreAudioExclusive(out);
                    let status = handle.to_status(true, None);
                    return Ok((handle, status));
                }
                Err(reason) => {
                    eprintln!("[MELUNE Audio] CoreAudio exclusive fallback to shared: {reason}");
                    shared
                        .bit_perfect_bypass
                        .store(false, std::sync::atomic::Ordering::Release);
                    let dev = resolve_output_device(preferred_device)?;
                    let fallback = open_persistent_output_stream(&dev, shared)?;
                    let handle = DesktopOutputHandle::Shared(fallback);
                    let status = handle.to_status(true, Some(reason));
                    return Ok((handle, status));
                }
            }
        }
        #[cfg(not(any(target_os = "windows", target_os = "macos")))]
        {
            shared
                .bit_perfect_bypass
                .store(false, std::sync::atomic::Ordering::Release);
            let dev = resolve_output_device(preferred_device)?;
            let fallback = open_persistent_output_stream_with_rate(&dev, shared, desired_sample_rate)?;
            let handle = DesktopOutputHandle::Shared(fallback);
            let status = handle.to_status(true, Some("当前平台暂使用共享输出模式".to_string()));
            return Ok((handle, status));
        }
    }

    shared
        .bit_perfect_bypass
        .store(false, std::sync::atomic::Ordering::Release);
    let dev = resolve_output_device(preferred_device)?;
    let out = open_persistent_output_stream_with_rate(&dev, shared, None)?;
    let handle = DesktopOutputHandle::Shared(out);
    let status = handle.to_status(false, None);
    Ok((handle, status))
}

#[cfg(target_os = "windows")]
mod win_wasapi {
    use std::mem::size_of;
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::{mpsc, Arc};
    use std::thread::{self, JoinHandle};
    use std::time::Duration;

    use windows::Win32::Devices::FunctionDiscovery::PKEY_Device_FriendlyName;
    use windows::Win32::Foundation::{CloseHandle, HANDLE, WAIT_OBJECT_0};
    use windows::Win32::Media::Audio::{
        eConsole, eRender, IAudioClient, IAudioRenderClient, IMMDevice, IMMDeviceEnumerator,
        MMDeviceEnumerator, AUDCLNT_E_BUFFER_SIZE_NOT_ALIGNED, AUDCLNT_E_DEVICE_INVALIDATED,
        AUDCLNT_E_DEVICE_IN_USE, AUDCLNT_SHAREMODE_EXCLUSIVE, AUDCLNT_STREAMFLAGS_EVENTCALLBACK,
        DEVICE_STATE_ACTIVE, WAVEFORMATEX, WAVEFORMATEXTENSIBLE, WAVEFORMATEXTENSIBLE_0,
        WAVE_FORMAT_PCM,
    };
    use windows::Win32::Media::KernelStreaming::{
        KSDATAFORMAT_SUBTYPE_PCM, SPEAKER_FRONT_LEFT, SPEAKER_FRONT_RIGHT, WAVE_FORMAT_EXTENSIBLE,
    };
    use windows::Win32::Media::Multimedia::KSDATAFORMAT_SUBTYPE_IEEE_FLOAT;
    use windows::Win32::System::Com::StructuredStorage::PropVariantToStringAlloc;
    use windows::Win32::System::Com::{
        CoCreateInstance, CoInitializeEx, CoTaskMemFree, CoUninitialize, CLSCTX_ALL,
        COINIT_MULTITHREADED, STGM_READ,
    };
    use windows::Win32::System::Threading::{
        CreateEventW, GetCurrentThread, SetThreadPriority, WaitForSingleObject,
        THREAD_PRIORITY_TIME_CRITICAL,
    };

    use super::{
        build_candidate_sample_rates, looks_like_usb_dac_name, pack_stereo_f32_to_pcm,
        ExclusivePcmEncoding,
    };
    use crate::audio::mixer::MixerSharedState;

    pub struct WasapiExclusiveOutput {
        stop_flag: Arc<AtomicBool>,
        join: Option<JoinHandle<()>>,
        pub sample_rate: u32,
        pub bit_depth: u16,
        pub device_name: String,
        pub is_usb_device: bool,
    }

    impl Drop for WasapiExclusiveOutput {
        fn drop(&mut self) {
            self.stop_flag.store(true, Ordering::Release);
            if let Some(handle) = self.join.take() {
                let _ = handle.join();
            }
        }
    }

    struct ComScope(bool);
    impl ComScope {
        fn init() -> Self {
            unsafe {
                let hr = CoInitializeEx(None, COINIT_MULTITHREADED);
                Self(hr.is_ok())
            }
        }
    }
    impl Drop for ComScope {
        fn drop(&mut self) {
            if self.0 {
                unsafe { CoUninitialize() };
            }
        }
    }

    struct WinEvent(HANDLE);
    impl Drop for WinEvent {
        fn drop(&mut self) {
            if !self.0.is_invalid() {
                unsafe {
                    let _ = CloseHandle(self.0);
                }
            }
        }
    }

    fn read_device_friendly_name(dev: &IMMDevice) -> String {
        unsafe {
            let Ok(store) = dev.OpenPropertyStore(STGM_READ) else {
                return "WASAPI Output".to_string();
            };
            let Ok(prop) = store.GetValue(&PKEY_Device_FriendlyName) else {
                return "WASAPI Output".to_string();
            };
            let Ok(pwstr) = PropVariantToStringAlloc(&prop) else {
                return "WASAPI Output".to_string();
            };
            let text = pwstr.to_string().unwrap_or_else(|_| "WASAPI Output".to_string());
            CoTaskMemFree(Some(pwstr.0 as *const _));
            text
        }
    }

    fn resolve_wasapi_device(preferred_name: Option<&str>) -> Result<(IMMDevice, String), String> {
        unsafe {
            let enumerator: IMMDeviceEnumerator =
                CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL)
                    .map_err(|e| format!("初始化 WASAPI 设备枚举器失败: {e}"))?;

            if let Some(target) = preferred_name.map(str::trim).filter(|s| !s.is_empty()) {
                if let Ok(collection) =
                    enumerator.EnumAudioEndpoints(eRender, DEVICE_STATE_ACTIVE)
                {
                    if let Ok(count) = collection.GetCount() {
                        for idx in 0..count {
                            if let Ok(dev) = collection.Item(idx) {
                                let name = read_device_friendly_name(&dev);
                                if name == target || name.contains(target) || target.contains(&name) {
                                    return Ok((dev, name));
                                }
                            }
                        }
                    }
                }
            }

            let dev = enumerator
                .GetDefaultAudioEndpoint(eRender, eConsole)
                .map_err(|e| format!("获取默认 WASAPI 输出设备失败: {e}"))?;
            let name = read_device_friendly_name(&dev);
            Ok((dev, name))
        }
    }

    fn build_waveformat_extensible(sample_rate: u32, enc: ExclusivePcmEncoding) -> WAVEFORMATEXTENSIBLE {
        let channels: u16 = 2;
        let container_bits: u16 = (enc.bytes_per_sample() * 8) as u16;
        let valid_bits: u16 = enc.bit_depth();
        let block_align = channels * (container_bits / 8);
        let avg_bytes = sample_rate * block_align as u32;

        if enc == ExclusivePcmEncoding::Pcm16Int {
            return WAVEFORMATEXTENSIBLE {
                Format: WAVEFORMATEX {
                    wFormatTag: WAVE_FORMAT_PCM as u16,
                    nChannels: channels,
                    nSamplesPerSec: sample_rate,
                    nAvgBytesPerSec: avg_bytes,
                    nBlockAlign: block_align,
                    wBitsPerSample: 16,
                    cbSize: 0,
                },
                Samples: WAVEFORMATEXTENSIBLE_0 {
                    wValidBitsPerSample: 16,
                },
                dwChannelMask: SPEAKER_FRONT_LEFT | SPEAKER_FRONT_RIGHT,
                SubFormat: KSDATAFORMAT_SUBTYPE_PCM,
            };
        }

        let subformat = match enc {
            ExclusivePcmEncoding::Float32 => KSDATAFORMAT_SUBTYPE_IEEE_FLOAT,
            _ => KSDATAFORMAT_SUBTYPE_PCM,
        };

        WAVEFORMATEXTENSIBLE {
            Format: WAVEFORMATEX {
                wFormatTag: WAVE_FORMAT_EXTENSIBLE as u16,
                nChannels: channels,
                nSamplesPerSec: sample_rate,
                nAvgBytesPerSec: avg_bytes,
                nBlockAlign: block_align,
                wBitsPerSample: container_bits,
                cbSize: (size_of::<WAVEFORMATEXTENSIBLE>() - size_of::<WAVEFORMATEX>()) as u16,
            },
            Samples: WAVEFORMATEXTENSIBLE_0 {
                wValidBitsPerSample: valid_bits,
            },
            dwChannelMask: SPEAKER_FRONT_LEFT | SPEAKER_FRONT_RIGHT,
            SubFormat: subformat,
        }
    }

    fn probe_exclusive_format(
        client: &IAudioClient,
        desired_sample_rate: Option<u32>,
    ) -> Result<(WAVEFORMATEXTENSIBLE, u32, ExclusivePcmEncoding), String> {
        let rates = build_candidate_sample_rates(desired_sample_rate);
        let encodings = [
            ExclusivePcmEncoding::Pcm24In32,
            ExclusivePcmEncoding::Pcm32Int,
            ExclusivePcmEncoding::Pcm24Packed,
            ExclusivePcmEncoding::Float32,
            ExclusivePcmEncoding::Pcm16Int,
        ];

        for sr in rates {
            for enc in encodings {
                let fmt = build_waveformat_extensible(sr, enc);
                let hr = unsafe {
                    client.IsFormatSupported(
                        AUDCLNT_SHAREMODE_EXCLUSIVE,
                        &fmt.Format as *const WAVEFORMATEX,
                        None,
                    )
                };
                if hr.is_ok() && hr.0 == 0 {
                    return Ok((fmt, sr, enc));
                }
            }
        }
        Err("当前设备不支持 WASAPI 独占 PCM 格式".to_string())
    }

    fn init_exclusive_client(
        device: &IMMDevice,
        fmt: &WAVEFORMATEXTENSIBLE,
        sample_rate: u32,
    ) -> Result<(IAudioClient, u32), String> {
        for attempt in 0..4 {
            let client: IAudioClient = unsafe {
                device
                    .Activate(CLSCTX_ALL, None)
                    .map_err(|e| format!("激活 WASAPI 客户端失败: {e}"))?
            };
            let mut default_period: i64 = 0;
            let mut min_period: i64 = 0;
            unsafe {
                let _ = client.GetDevicePeriod(Some(&mut default_period), Some(&mut min_period));
            }
            // Prefer ~10–20ms device-aligned exclusive period for click-free USB DAC playback
            let mut period = default_period.max(min_period).max(100_000);

            let res = unsafe {
                client.Initialize(
                    AUDCLNT_SHAREMODE_EXCLUSIVE,
                    AUDCLNT_STREAMFLAGS_EVENTCALLBACK,
                    period,
                    period,
                    &fmt.Format as *const WAVEFORMATEX,
                    None,
                )
            };

            match res {
                Ok(()) => {
                    let frames = unsafe {
                        client
                            .GetBufferSize()
                            .map_err(|e| format!("获取独占缓冲区大小失败: {e}"))?
                    };
                    return Ok((client, frames));
                }
                Err(err) if err.code() == AUDCLNT_E_BUFFER_SIZE_NOT_ALIGNED => {
                    let aligned_frames = unsafe { client.GetBufferSize().unwrap_or(0) };
                    if aligned_frames == 0 {
                        return Err("WASAPI 独占缓冲区对齐失败".to_string());
                    }
                    period = (((10_000_000.0 * aligned_frames as f64) / sample_rate as f64) + 0.5)
                        as i64;
                    let retry_client: IAudioClient = unsafe {
                        device
                            .Activate(CLSCTX_ALL, None)
                            .map_err(|e| format!("重建对齐 WASAPI 客户端失败: {e}"))?
                    };
                    unsafe {
                        retry_client
                            .Initialize(
                                AUDCLNT_SHAREMODE_EXCLUSIVE,
                                AUDCLNT_STREAMFLAGS_EVENTCALLBACK,
                                period,
                                period,
                                &fmt.Format as *const WAVEFORMATEX,
                                None,
                            )
                            .map_err(|e| format!("WASAPI 独占对齐初始化失败: {e}"))?;
                    }
                    let frames = unsafe {
                        retry_client
                            .GetBufferSize()
                            .map_err(|e| format!("获取对齐独占缓冲区失败: {e}"))?
                    };
                    return Ok((retry_client, frames));
                }
                Err(err) if err.code() == AUDCLNT_E_DEVICE_IN_USE => {
                    if attempt < 3 {
                        thread::sleep(Duration::from_millis(60));
                        continue;
                    }
                    return Err("音频设备正被其他应用占用，已自动回退到共享模式".to_string());
                }
                Err(err) => {
                    return Err(format!("无法以独占模式打开设备 ({})", err.code().0));
                }
            }
        }
        Err("音频设备正被其他应用占用，已自动回退到共享模式".to_string())
    }

    pub fn open_wasapi_exclusive_stream(
        preferred_device: Option<&str>,
        desired_sample_rate: Option<u32>,
        shared: Arc<MixerSharedState>,
    ) -> Result<WasapiExclusiveOutput, String> {
        let stop_flag = Arc::new(AtomicBool::new(false));
        let stop_clone = stop_flag.clone();
        let pref_owned = preferred_device.map(|s| s.to_string());
        let (init_tx, init_rx) = mpsc::channel::<Result<(u32, u16, String, bool), String>>();

        let join = thread::Builder::new()
            .name("melune-wasapi-exclusive".to_string())
            .spawn(move || {
                let _com = ComScope::init();
                let (device, device_name) = match resolve_wasapi_device(pref_owned.as_deref()) {
                    Ok(pair) => pair,
                    Err(e) => {
                        let _ = init_tx.send(Err(e));
                        return;
                    }
                };
                let probe_client: IAudioClient = match unsafe { device.Activate(CLSCTX_ALL, None) } {
                    Ok(c) => c,
                    Err(e) => {
                        let _ = init_tx.send(Err(format!("激活 WASAPI 探测客户端失败: {e}")));
                        return;
                    }
                };
                let (fmt, sample_rate, encoding) =
                    match probe_exclusive_format(&probe_client, desired_sample_rate) {
                        Ok(v) => v,
                        Err(e) => {
                            let _ = init_tx.send(Err(e));
                            return;
                        }
                    };
                drop(probe_client);

                let (client, buffer_frames) = match init_exclusive_client(&device, &fmt, sample_rate)
                {
                    Ok(v) => v,
                    Err(e) => {
                        let _ = init_tx.send(Err(e));
                        return;
                    }
                };

                let event_handle = match unsafe { CreateEventW(None, false, false, None) } {
                    Ok(h) => WinEvent(h),
                    Err(e) => {
                        let _ = init_tx.send(Err(format!("创建 WASAPI 事件句柄失败: {e}")));
                        return;
                    }
                };
                if let Err(e) = unsafe { client.SetEventHandle(event_handle.0) } {
                    let _ = init_tx.send(Err(format!("绑定 WASAPI 事件失败: {e}")));
                    return;
                }
                let render_client: IAudioRenderClient = match unsafe { client.GetService() } {
                    Ok(rc) => rc,
                    Err(e) => {
                        let _ = init_tx.send(Err(format!("获取 WASAPI 渲染客户端失败: {e}")));
                        return;
                    }
                };

                // Pre-fill initial silence buffer before starting event-driven exclusive DMA
                unsafe {
                    if let Ok(ptr) = render_client.GetBuffer(buffer_frames) {
                        let total_bytes =
                            buffer_frames as usize * 2 * encoding.bytes_per_sample();
                        std::ptr::write_bytes(ptr, 0, total_bytes);
                        let _ = render_client.ReleaseBuffer(buffer_frames, 0);
                    }
                }

                if let Err(e) = unsafe { client.Start() } {
                    let _ = init_tx.send(Err(format!("启动 WASAPI 独占流失败: {e}")));
                    return;
                }

                shared.notify_output_sample_rate(sample_rate);
                let is_usb = looks_like_usb_dac_name(&device_name);
                let bit_depth = encoding.bit_depth();
                let _ = init_tx.send(Ok((sample_rate, bit_depth, device_name, is_usb)));

                unsafe {
                    let _ = SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_TIME_CRITICAL);
                }

                let frames = buffer_frames as usize;
                let mut stereo_scratch = vec![0.0_f32; frames * 2];
                let bytes_per_frame = 2 * encoding.bytes_per_sample();

                while !stop_clone.load(Ordering::Acquire) {
                    let wait = unsafe { WaitForSingleObject(event_handle.0, 45) };
                    if stop_clone.load(Ordering::Acquire) {
                        break;
                    }
                    if wait != WAIT_OBJECT_0 {
                        continue;
                    }

                    let ptr = match unsafe { render_client.GetBuffer(buffer_frames) } {
                        Ok(p) => p,
                        Err(err) => {
                            if err.code() == AUDCLNT_E_DEVICE_INVALIDATED {
                                shared.stream_error_flag.store(true, Ordering::Release);
                                break;
                            }
                            continue;
                        }
                    };

                    shared.render_stereo_block(&mut stereo_scratch);
                    let out_bytes = unsafe {
                        std::slice::from_raw_parts_mut(ptr, frames * bytes_per_frame)
                    };
                    pack_stereo_f32_to_pcm(&stereo_scratch, frames, encoding, out_bytes);

                    if let Err(err) = unsafe { render_client.ReleaseBuffer(buffer_frames, 0) } {
                        if err.code() == AUDCLNT_E_DEVICE_INVALIDATED {
                            shared.stream_error_flag.store(true, Ordering::Release);
                            break;
                        }
                    }
                }

                unsafe {
                    let _ = client.Stop();
                }
            })
            .map_err(|e| format!("创建 WASAPI 独占线程失败: {e}"))?;

        match init_rx.recv_timeout(Duration::from_secs(4)) {
            Ok(Ok((sample_rate, bit_depth, device_name, is_usb_device))) => {
                Ok(WasapiExclusiveOutput {
                    stop_flag,
                    join: Some(join),
                    sample_rate,
                    bit_depth,
                    device_name,
                    is_usb_device,
                })
            }
            Ok(Err(e)) => {
                stop_flag.store(true, Ordering::Release);
                let _ = join.join();
                Err(e)
            }
            Err(_) => {
                stop_flag.store(true, Ordering::Release);
                let _ = join.join();
                Err("WASAPI 独占模式初始化超时，已自动回退到共享模式".to_string())
            }
        }
    }
}

#[cfg(target_os = "macos")]
mod mac_coreaudio {
    use std::ffi::c_void;
    use std::mem::size_of;
    use std::sync::Arc;

    use coreaudio_sys::{
        kAudioDevicePropertyAvailableNominalSampleRates, kAudioDevicePropertyHogMode,
        kAudioDevicePropertyNominalSampleRate, kAudioDevicePropertyTransportType,
        kAudioDeviceTransportTypeUSB, kAudioHardwarePropertyDefaultOutputDevice,
        kAudioObjectPropertyElementMain, kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyScopeOutput, kAudioObjectSystemObject, AudioDeviceID,
        AudioObjectGetPropertyData, AudioObjectGetPropertyDataSize, AudioObjectPropertyAddress,
        AudioObjectSetPropertyData, AudioValueRange,
    };

    use super::looks_like_usb_dac_name;
    use crate::audio::decoder::resolve_output_device;
    use crate::audio::mixer::{
        open_persistent_output_stream_with_rate, MixerSharedState, PersistentAudioOutput,
    };

    pub struct CoreAudioExclusiveOutput {
        pub output: PersistentAudioOutput,
        device_id: AudioDeviceID,
        previous_sample_rate: Option<f64>,
        hog_acquired: bool,
        pub is_usb_device: bool,
    }

    impl Drop for CoreAudioExclusiveOutput {
        fn drop(&mut self) {
            if let Some(prev_sr) = self.previous_sample_rate {
                let addr = AudioObjectPropertyAddress {
                    mSelector: kAudioDevicePropertyNominalSampleRate,
                    mScope: kAudioObjectPropertyScopeGlobal,
                    mElement: kAudioObjectPropertyElementMain,
                };
                unsafe {
                    let _ = AudioObjectSetPropertyData(
                        self.device_id,
                        &addr,
                        0,
                        std::ptr::null(),
                        size_of::<f64>() as u32,
                        &prev_sr as *const f64 as *const c_void,
                    );
                }
            }
            if self.hog_acquired {
                let release_pid: i32 = -1;
                let addr = AudioObjectPropertyAddress {
                    mSelector: kAudioDevicePropertyHogMode,
                    mScope: kAudioObjectPropertyScopeGlobal,
                    mElement: kAudioObjectPropertyElementMain,
                };
                unsafe {
                    let _ = AudioObjectSetPropertyData(
                        self.device_id,
                        &addr,
                        0,
                        std::ptr::null(),
                        size_of::<i32>() as u32,
                        &release_pid as *const i32 as *const c_void,
                    );
                }
            }
        }
    }

    fn default_macos_output_device_id() -> Result<AudioDeviceID, String> {
        let addr = AudioObjectPropertyAddress {
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain,
        };
        let mut device_id: AudioDeviceID = 0;
        let mut data_size = size_of::<AudioDeviceID>() as u32;
        let status = unsafe {
            AudioObjectGetPropertyData(
                kAudioObjectSystemObject,
                &addr,
                0,
                std::ptr::null(),
                &mut data_size,
                &mut device_id as *mut AudioDeviceID as *mut c_void,
            )
        };
        if status != 0 || device_id == 0 {
            return Err(format!("无法获取 macOS 默认音频设备 (OSStatus={status})"));
        }
        Ok(device_id)
    }

    fn read_transport_is_usb(device_id: AudioDeviceID) -> bool {
        let addr = AudioObjectPropertyAddress {
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain,
        };
        let mut transport: u32 = 0;
        let mut data_size = size_of::<u32>() as u32;
        let status = unsafe {
            AudioObjectGetPropertyData(
                device_id,
                &addr,
                0,
                std::ptr::null(),
                &mut data_size,
                &mut transport as *mut u32 as *mut c_void,
            )
        };
        status == 0 && transport == kAudioDeviceTransportTypeUSB
    }

    fn read_nominal_sample_rate(device_id: AudioDeviceID) -> Option<f64> {
        let addr = AudioObjectPropertyAddress {
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain,
        };
        let mut sr: f64 = 0.0;
        let mut data_size = size_of::<f64>() as u32;
        let status = unsafe {
            AudioObjectGetPropertyData(
                device_id,
                &addr,
                0,
                std::ptr::null(),
                &mut data_size,
                &mut sr as *mut f64 as *mut c_void,
            )
        };
        if status == 0 && sr > 0.0 {
            Some(sr)
        } else {
            None
        }
    }

    fn supports_sample_rate(device_id: AudioDeviceID, target: f64) -> bool {
        let addr = AudioObjectPropertyAddress {
            mSelector: kAudioDevicePropertyAvailableNominalSampleRates,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain,
        };
        let mut data_size: u32 = 0;
        let status = unsafe {
            AudioObjectGetPropertyDataSize(device_id, &addr, 0, std::ptr::null(), &mut data_size)
        };
        if status != 0 || data_size == 0 {
            return false;
        }
        let count = (data_size as usize) / size_of::<AudioValueRange>();
        let mut ranges = vec![
            AudioValueRange {
                mMinimum: 0.0,
                mMaximum: 0.0,
            };
            count
        ];
        let status2 = unsafe {
            AudioObjectGetPropertyData(
                device_id,
                &addr,
                0,
                std::ptr::null(),
                &mut data_size,
                ranges.as_mut_ptr() as *mut c_void,
            )
        };
        if status2 != 0 {
            return false;
        }
        ranges
            .iter()
            .any(|r| target + 1.0 >= r.mMinimum && target - 1.0 <= r.mMaximum)
    }

    pub fn open_coreaudio_exclusive_stream(
        preferred_device: Option<&str>,
        desired_sample_rate: Option<u32>,
        shared: Arc<MixerSharedState>,
    ) -> Result<CoreAudioExclusiveOutput, String> {
        let device_id = default_macos_output_device_id()?;
        let pid = std::process::id() as i32;
        let hog_addr = AudioObjectPropertyAddress {
            mSelector: kAudioDevicePropertyHogMode,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain,
        };
        let hog_status = unsafe {
            AudioObjectSetPropertyData(
                device_id,
                &hog_addr,
                0,
                std::ptr::null(),
                size_of::<i32>() as u32,
                &pid as *const i32 as *const c_void,
            )
        };
        if hog_status != 0 {
            return Err(format!(
                "CoreAudio 独占模式申请失败 (OSStatus={hog_status})，设备可能已被其他应用占用"
            ));
        }

        let previous_sample_rate = read_nominal_sample_rate(device_id);
        let mut applied_rate: Option<u32> = None;
        if let Some(target_u32) = desired_sample_rate.filter(|&r| r >= 8_000) {
            let target_f64 = target_u32 as f64;
            if supports_sample_rate(device_id, target_f64) {
                let sr_addr = AudioObjectPropertyAddress {
                    mSelector: kAudioDevicePropertyNominalSampleRate,
                    mScope: kAudioObjectPropertyScopeGlobal,
                    mElement: kAudioObjectPropertyElementMain,
                };
                let set_status = unsafe {
                    AudioObjectSetPropertyData(
                        device_id,
                        &sr_addr,
                        0,
                        std::ptr::null(),
                        size_of::<f64>() as u32,
                        &target_f64 as *const f64 as *const c_void,
                    )
                };
                if set_status == 0 {
                    applied_rate = Some(target_u32);
                }
            }
        }

        let dev = resolve_output_device(preferred_device)?;
        let output = match open_persistent_output_stream_with_rate(&dev, shared, applied_rate) {
            Ok(out) => out,
            Err(err) => {
                // Release Hog Mode immediately on stream open failure
                let release_pid: i32 = -1;
                unsafe {
                    let _ = AudioObjectSetPropertyData(
                        device_id,
                        &hog_addr,
                        0,
                        std::ptr::null(),
                        size_of::<i32>() as u32,
                        &release_pid as *const i32 as *const c_void,
                    );
                }
                return Err(err);
            }
        };

        let is_usb_device =
            read_transport_is_usb(device_id) || looks_like_usb_dac_name(&output.device_name);

        Ok(CoreAudioExclusiveOutput {
            output,
            device_id,
            previous_sample_rate: if applied_rate.is_some() {
                previous_sample_rate
            } else {
                None
            },
            hog_acquired: true,
            is_usb_device,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn prioritizes_native_track_sample_rate_first() {
        let rates = build_candidate_sample_rates(Some(96_000));
        assert_eq!(rates[0], 96_000);
        assert!(rates.contains(&48_000));
        assert!(rates.contains(&44_100));
        assert!(rates.contains(&192_000));
    }

    #[test]
    fn detects_usb_dac_device_names() {
        assert!(looks_like_usb_dac_name("Speakers (FiiO KA13 USB DAC)"));
        assert!(looks_like_usb_dac_name("Moondrop Dawn Pro Type-C"));
        assert!(!looks_like_usb_dac_name("Realtek High Definition Audio"));
    }

    #[test]
    fn packs_24_in_32_and_24_packed_bit_accurately() {
        let stereo = [1.0_f32, -1.0_f32];
        let mut buf32 = [0u8; 8];
        pack_stereo_f32_to_pcm(&stereo, 1, ExclusivePcmEncoding::Pcm24In32, &mut buf32);
        let l = i32::from_le_bytes(buf32[0..4].try_into().unwrap());
        let r = i32::from_le_bytes(buf32[4..8].try_into().unwrap());
        assert_eq!(l, 8_388_607 << 8);
        assert_eq!(r, -8_388_607 << 8);

        let mut buf24 = [0u8; 6];
        pack_stereo_f32_to_pcm(&stereo, 1, ExclusivePcmEncoding::Pcm24Packed, &mut buf24);
        assert_eq!(buf24[0..3], [0xFF, 0xFF, 0x7F]);
    }
}
