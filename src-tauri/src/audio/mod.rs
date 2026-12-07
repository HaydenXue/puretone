pub mod cache;
pub mod decoder;
pub mod dsp;
pub mod smtc;

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{mpsc, Arc, Mutex};
use std::thread;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};
use tauri::{AppHandle, Emitter, State};

use crate::http::HttpState;
use cache::{AudioCacheStats, DiskAudioCache, PreparedStreamMedia, ProgressiveStreamState};
use decoder::{
    list_output_devices, run_playback_file, run_playback_source, DesktopAudioOutputDevice,
    SharedAudioControl,
};
use dsp::preset_bands;
use smtc::SystemMediaControls;
use symphonia::core::io::MediaSource;

#[derive(Debug, Clone, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PlayerTrackMetadata {
    pub title: String,
    pub artist: String,
    pub album: String,
    pub cover_url: Option<String>,
    pub duration_ms: Option<u64>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlayerLoadOptions {
    pub url: String,
    pub headers: Option<HashMap<String, String>>,
    pub metadata: PlayerTrackMetadata,
    pub auto_play: Option<bool>,
    pub track_seq: u64,
    pub cache_key: Option<String>,
    pub queue_index: Option<i64>,
    pub start_position_ms: Option<u64>,
    pub is_recovery: Option<bool>,
    pub variant_id: Option<String>,
    pub audio_track_index: Option<i32>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PlayerStateSnapshot {
    pub is_playing: bool,
    pub is_buffering: bool,
    pub current_time_ms: u64,
    pub duration_ms: u64,
    pub volume: f32,
    pub speed: f32,
    pub repeat_one: bool,
    pub track_seq: u64,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PlayerTimeEvent {
    pub current_time_ms: u64,
    pub duration_ms: u64,
    pub is_playing: bool,
    pub track_seq: u64,
    pub sampled_at: u64,
    pub energy: f32,
    pub spectrum: Vec<u8>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PlayerStateEvent {
    pub is_playing: bool,
    pub is_buffering: bool,
    pub ended: bool,
    pub track_seq: u64,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PlayerErrorEvent {
    pub code: String,
    pub message: String,
    pub track_seq: u64,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MediaCommandEvent {
    pub command: String,
    pub position_ms: Option<u64>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PlaybackRecoveryEvent {
    pub reason: String,
    pub position_ms: u64,
    pub error_code: String,
    pub message: String,
    pub track_seq: u64,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct OkResult {
    pub ok: bool,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CachedResult {
    pub cached: bool,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RemovedResult {
    pub removed: bool,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ClearedResult {
    pub cleared: bool,
}

enum SmtcMsg {
    Metadata {
        title: String,
        artist: String,
        album: String,
        cover_url: Option<String>,
        duration_ms: Option<u64>,
    },
    Playback {
        is_playing: bool,
        position_ms: u64,
    },
    Stopped,
}

pub struct AudioEngineState {
    app: AppHandle,
    cache: Arc<DiskAudioCache>,
    active_control: Mutex<Option<Arc<SharedAudioControl>>>,
    active_file: Mutex<Option<PathBuf>>,
    active_stream: Mutex<Option<Arc<ProgressiveStreamState>>>,
    active_audio_track_index: Mutex<Option<i32>>,
    preferred_device: Mutex<Option<String>>,
    track_seq: AtomicU64,
    is_buffering: AtomicBool,
    volume: Mutex<f32>,
    speed: Mutex<f32>,
    repeat_one: AtomicBool,
    eq_bands: Mutex<[f32; 10]>,
    output_gain_db: Mutex<f32>,
    smtc_tx: Mutex<Option<mpsc::Sender<SmtcMsg>>>,
}

impl AudioEngineState {
    pub fn new(app: AppHandle, cache_root: &Path, hwnd_raw: Option<usize>) -> Result<Self, String> {
        let cache = Arc::new(DiskAudioCache::open(cache_root)?);

        // Dedicated thread for OS media controls (Windows SMTC / macOS NowPlaying)
        let (smtc_tx, smtc_rx) = mpsc::channel::<SmtcMsg>();
        let smtc_app = app.clone();
        thread::spawn(move || {
            let hwnd = hwnd_raw.map(|p| p as *mut std::ffi::c_void);
            let mut smtc = SystemMediaControls::new(smtc_app, hwnd);
            while let Ok(msg) = smtc_rx.recv() {
                match msg {
                    SmtcMsg::Metadata {
                        title,
                        artist,
                        album,
                        cover_url,
                        duration_ms,
                    } => {
                        smtc.set_metadata(
                            &title,
                            &artist,
                            &album,
                            cover_url.as_deref(),
                            duration_ms,
                        );
                    }
                    SmtcMsg::Playback {
                        is_playing,
                        position_ms,
                    } => {
                        smtc.set_playback(is_playing, position_ms);
                    }
                    SmtcMsg::Stopped => smtc.set_stopped(),
                }
            }
        });

        Ok(Self {
            app,
            cache,
            active_control: Mutex::new(None),
            active_file: Mutex::new(None),
            active_stream: Mutex::new(None),
            active_audio_track_index: Mutex::new(None),
            preferred_device: Mutex::new(None),
            track_seq: AtomicU64::new(0),
            is_buffering: AtomicBool::new(false),
            volume: Mutex::new(1.0),
            speed: Mutex::new(1.0),
            repeat_one: AtomicBool::new(false),
            eq_bands: Mutex::new([0.0; 10]),
            output_gain_db: Mutex::new(0.0),
            smtc_tx: Mutex::new(Some(smtc_tx)),
        })
    }

    pub fn spawn_time_ticker(engine: Arc<Self>) {
        thread::spawn(move || loop {
            thread::sleep(Duration::from_millis(120));
            let ctrl = engine
                .active_control
                .lock()
                .ok()
                .and_then(|g| g.clone());
            if let Some(c) = ctrl {
                let is_playing = c.playing.load(Ordering::Relaxed);
                if !is_playing {
                    continue;
                }
                let pos = c.current_position_ms();
                let dur = c.duration_ms.load(Ordering::Relaxed);
                let seq = engine.track_seq.load(Ordering::Relaxed);
                let energy = (c.rms_energy_milli.load(Ordering::Relaxed) as f32 / 1000.0).clamp(0.0, 1.0);
                let spectrum = c.snapshot_spectrum();
                let sampled_at = SystemTime::now()
                    .duration_since(UNIX_EPOCH)
                    .map(|d| d.as_millis() as u64)
                    .unwrap_or(0);
                let _ = engine.app.emit(
                    "echo-player://time-update",
                    PlayerTimeEvent {
                        current_time_ms: pos,
                        duration_ms: dur,
                        is_playing,
                        track_seq: seq,
                        sampled_at,
                        energy,
                        spectrum,
                    },
                );
            }
        });
    }

    pub fn is_playing(&self) -> bool {
        self.active_control
            .lock()
            .ok()
            .and_then(|g| g.as_ref().map(|c| c.playing.load(Ordering::Relaxed)))
            .unwrap_or(false)
    }

    fn send_smtc(&self, msg: SmtcMsg) {
        if let Ok(guard) = self.smtc_tx.lock() {
            if let Some(tx) = guard.as_ref() {
                let _ = tx.send(msg);
            }
        }
    }

    fn emit_state(&self, is_playing: bool, is_buffering: bool, ended: bool, seq: u64) {
        let _ = self.app.emit(
            "echo-player://state-change",
            PlayerStateEvent {
                is_playing,
                is_buffering,
                ended,
                track_seq: seq,
            },
        );
    }

    fn stop_active_decoder(&self) {
        if let Ok(mut sguard) = self.active_stream.lock() {
            if let Some(prev_stream) = sguard.take() {
                prev_stream.cancel();
            }
        }
        if let Ok(mut guard) = self.active_control.lock() {
            if let Some(prev) = guard.take() {
                prev.playing.store(false, Ordering::Relaxed);
                prev.stop_flag.store(true, Ordering::Relaxed);
            }
        }
    }

    fn prepare_control(
        &self,
        start_position_ms: u64,
        expected_duration_ms: u64,
        auto_play: bool,
    ) -> Arc<SharedAudioControl> {
        let ctrl = Arc::new(SharedAudioControl::new());
        ctrl.playing.store(auto_play, Ordering::Relaxed);
        ctrl.repeat_one
            .store(self.repeat_one.load(Ordering::Relaxed), Ordering::Relaxed);
        ctrl.duration_ms
            .store(expected_duration_ms, Ordering::Relaxed);
        ctrl.reset_timeline(start_position_ms);
        let speed = *self.speed.lock().unwrap_or_else(|e| e.into_inner());
        ctrl.speed_milli
            .store((speed * 1000.0).round() as u64, Ordering::Relaxed);

        if let Ok(mut dsp) = ctrl.dsp.lock() {
            let vol = *self.volume.lock().unwrap_or_else(|e| e.into_inner());
            let bands = *self.eq_bands.lock().unwrap_or_else(|e| e.into_inner());
            let gain = *self.output_gain_db.lock().unwrap_or_else(|e| e.into_inner());
            dsp.set_volume(vol);
            dsp.set_eq_bands(&bands);
            dsp.set_output_gain_db(gain);
            if auto_play {
                dsp.start_fade(0.0, 0);
                dsp.start_fade(1.0, 220);
            }
        }
        ctrl
    }

    fn start_file_playback(
        &self,
        file_path: PathBuf,
        audio_track_index: Option<i32>,
        seq: u64,
        start_position_ms: u64,
        expected_duration_ms: u64,
        auto_play: bool,
    ) {
        self.stop_active_decoder();
        let ctrl = self.prepare_control(start_position_ms, expected_duration_ms, auto_play);

        if let Ok(mut guard) = self.active_control.lock() {
            *guard = Some(ctrl.clone());
        }
        if let Ok(mut fguard) = self.active_file.lock() {
            *fguard = Some(file_path.clone());
        }
        if let Ok(mut tguard) = self.active_audio_track_index.lock() {
            *tguard = audio_track_index;
        }

        let preferred_device = self
            .preferred_device
            .lock()
            .ok()
            .and_then(|g| g.clone());
        let app_end = self.app.clone();
        let app_err = self.app.clone();

        self.is_buffering.store(false, Ordering::Relaxed);
        self.emit_state(auto_play, false, false, seq);
        self.send_smtc(SmtcMsg::Playback {
            is_playing: auto_play,
            position_ms: start_position_ms,
        });

        thread::spawn(move || {
            let _ = run_playback_file(
                &file_path,
                audio_track_index,
                preferred_device.as_deref(),
                start_position_ms,
                ctrl,
                move || {
                    let _ = app_end.emit(
                        "echo-player://state-change",
                        PlayerStateEvent {
                            is_playing: false,
                            is_buffering: false,
                            ended: true,
                            track_seq: seq,
                        },
                    );
                },
                move |msg| {
                    let _ = app_err.emit(
                        "echo-player://error",
                        PlayerErrorEvent {
                            code: "RUST_DECODE_ERROR".to_string(),
                            message: msg,
                            track_seq: seq,
                        },
                    );
                },
            );
        });
    }

    fn start_progressive_playback(
        &self,
        source: Box<dyn MediaSource>,
        shared: Arc<ProgressiveStreamState>,
        audio_track_index: Option<i32>,
        seq: u64,
        start_position_ms: u64,
        expected_duration_ms: u64,
        auto_play: bool,
    ) {
        self.stop_active_decoder();
        let ctrl = self.prepare_control(start_position_ms, expected_duration_ms, auto_play);

        if let Ok(mut guard) = self.active_control.lock() {
            *guard = Some(ctrl.clone());
        }
        if let Ok(mut sguard) = self.active_stream.lock() {
            *sguard = Some(Arc::clone(&shared));
        }
        if let Ok(mut fguard) = self.active_file.lock() {
            *fguard = None;
        }
        if let Ok(mut tguard) = self.active_audio_track_index.lock() {
            *tguard = audio_track_index;
        }

        let preferred_device = self
            .preferred_device
            .lock()
            .ok()
            .and_then(|g| g.clone());
        let app_end = self.app.clone();
        let app_err = self.app.clone();

        self.is_buffering.store(false, Ordering::Relaxed);
        self.emit_state(auto_play, false, false, seq);
        self.send_smtc(SmtcMsg::Playback {
            is_playing: auto_play,
            position_ms: start_position_ms,
        });

        thread::spawn(move || {
            let _ = run_playback_source(
                source,
                None,
                audio_track_index,
                preferred_device.as_deref(),
                start_position_ms,
                ctrl,
                move || {
                    let _ = app_end.emit(
                        "echo-player://state-change",
                        PlayerStateEvent {
                            is_playing: false,
                            is_buffering: false,
                            ended: true,
                            track_seq: seq,
                        },
                    );
                },
                move |msg| {
                    let _ = app_err.emit(
                        "echo-player://error",
                        PlayerErrorEvent {
                            code: "RUST_DECODE_ERROR".to_string(),
                            message: msg,
                            track_seq: seq,
                        },
                    );
                },
            );
        });
    }

    pub async fn load(&self, http: &HttpState, options: PlayerLoadOptions) -> Result<(), String> {
        let seq = options.track_seq;
        self.track_seq.store(seq, Ordering::Relaxed);
        self.stop_active_decoder();
        self.is_buffering.store(true, Ordering::Relaxed);
        self.emit_state(false, true, false, seq);

        self.send_smtc(SmtcMsg::Metadata {
            title: options.metadata.title.clone(),
            artist: options.metadata.artist.clone(),
            album: options.metadata.album.clone(),
            cover_url: options.metadata.cover_url.clone(),
            duration_ms: options.metadata.duration_ms,
        });

        let raw_url = options.url.trim();
        let local_path_opt = if let Some(stripped) = raw_url.strip_prefix("file://") {
            let decoded = url::Url::parse(raw_url)
                .ok()
                .and_then(|u| u.to_file_path().ok())
                .unwrap_or_else(|| PathBuf::from(stripped.trim_start_matches('/')));
            Some(decoded)
        } else if Path::new(raw_url).exists() {
            Some(PathBuf::from(raw_url))
        } else {
            None
        };

        let expected_dur = options.metadata.duration_ms.unwrap_or(0);
        let auto_play = options.auto_play.unwrap_or(true);
        let start_pos = options.start_position_ms.unwrap_or(0);
        let track_idx = options.audio_track_index.filter(|&i| i >= 0);

        if let Some(local_path) = local_path_opt {
            if self.track_seq.load(Ordering::Relaxed) != seq {
                return Ok(());
            }
            self.start_file_playback(
                local_path,
                track_idx,
                seq,
                start_pos,
                expected_dur,
                auto_play,
            );
            return Ok(());
        }

        let client = http.client_for_downloads();
        let prepared = self
            .cache
            .prepare_progressive_stream(
                &client,
                raw_url,
                options.headers.as_ref(),
                options.cache_key.as_deref(),
                options.metadata.duration_ms,
            )
            .await;

        if self.track_seq.load(Ordering::Relaxed) != seq {
            if let Ok(PreparedStreamMedia::Progressive { shared, source, .. }) = prepared {
                shared.cancel();
                drop(source);
            }
            return Ok(());
        }

        match prepared {
            Ok(PreparedStreamMedia::CachedFile(path)) => {
                self.start_file_playback(path, track_idx, seq, start_pos, expected_dur, auto_play);
                Ok(())
            }
            Ok(PreparedStreamMedia::Progressive {
                source,
                shared,
                suspected_short_trial,
            }) => {
                if suspected_short_trial && !options.is_recovery.unwrap_or(false) {
                    let _ = self.app.emit(
                        "echo-player://playback-recovery",
                        PlaybackRecoveryEvent {
                            reason: "short_trial_stream".to_string(),
                            position_ms: start_pos,
                            error_code: "TRIAL_CLIP_DETECTED".to_string(),
                            message: "检测到疑似试听片段，尝试自动切换完整音源".to_string(),
                            track_seq: seq,
                        },
                    );
                }
                self.start_progressive_playback(
                    Box::new(source),
                    shared,
                    track_idx,
                    seq,
                    start_pos,
                    expected_dur,
                    auto_play,
                );
                Ok(())
            }
            Err(err) => {
                self.is_buffering.store(false, Ordering::Relaxed);
                self.emit_state(false, false, false, seq);
                let _ = self.app.emit(
                    "echo-player://playback-recovery",
                    PlaybackRecoveryEvent {
                        reason: "stream_error".to_string(),
                        position_ms: start_pos,
                        error_code: "STREAM_FETCH_ERROR".to_string(),
                        message: err.clone(),
                        track_seq: seq,
                    },
                );
                Err(err)
            }
        }
    }

    pub fn play(&self) {
        let seq = self.track_seq.load(Ordering::Relaxed);
        if let Ok(guard) = self.active_control.lock() {
            if let Some(ctrl) = guard.as_ref() {
                if let Ok(mut dsp) = ctrl.dsp.lock() {
                    dsp.start_fade(1.0, 140);
                }
                ctrl.playing.store(true, Ordering::Relaxed);
                let pos = ctrl.current_position_ms();
                self.emit_state(true, false, false, seq);
                self.send_smtc(SmtcMsg::Playback {
                    is_playing: true,
                    position_ms: pos,
                });
            }
        }
    }

    pub fn pause(&self) {
        let seq = self.track_seq.load(Ordering::Relaxed);
        if let Ok(guard) = self.active_control.lock() {
            if let Some(ctrl) = guard.as_ref() {
                ctrl.playing.store(false, Ordering::Relaxed);
                let pos = ctrl.current_position_ms();
                self.emit_state(false, false, false, seq);
                self.send_smtc(SmtcMsg::Playback {
                    is_playing: false,
                    position_ms: pos,
                });
            }
        }
    }

    pub async fn fade_out_and_pause(&self, duration_ms: u32) {
        let ms = duration_ms.clamp(50, 5000);
        if let Ok(guard) = self.active_control.lock() {
            if let Some(ctrl) = guard.as_ref() {
                if let Ok(mut dsp) = ctrl.dsp.lock() {
                    dsp.start_fade(0.0, ms);
                }
            }
        }
        tokio::time::sleep(Duration::from_millis(ms as u64)).await;
        self.pause();
    }

    pub fn stop(&self) {
        let seq = self.track_seq.load(Ordering::Relaxed);
        self.stop_active_decoder();
        self.is_buffering.store(false, Ordering::Relaxed);
        self.emit_state(false, false, false, seq);
        self.send_smtc(SmtcMsg::Stopped);
    }

    pub fn seek(&self, position_ms: u64) {
        let seq = self.track_seq.load(Ordering::Relaxed);
        if let Ok(guard) = self.active_control.lock() {
            if let Some(ctrl) = guard.as_ref() {
                let clamped = ctrl.request_seek(position_ms);
                let is_playing = ctrl.playing.load(Ordering::Relaxed);
                let dur = ctrl.duration_ms.load(Ordering::Relaxed);
                let energy = (ctrl.rms_energy_milli.load(Ordering::Relaxed) as f32 / 1000.0).clamp(0.0, 1.0);
                let spectrum = ctrl.snapshot_spectrum();
                let sampled_at = SystemTime::now()
                    .duration_since(UNIX_EPOCH)
                    .map(|d| d.as_millis() as u64)
                    .unwrap_or(0);
                let _ = self.app.emit(
                    "echo-player://time-update",
                    PlayerTimeEvent {
                        current_time_ms: clamped,
                        duration_ms: dur,
                        is_playing,
                        track_seq: seq,
                        sampled_at,
                        energy,
                        spectrum,
                    },
                );
                self.send_smtc(SmtcMsg::Playback {
                    is_playing,
                    position_ms: clamped,
                });
            }
        }
    }

    pub fn set_volume(&self, volume: f32) {
        let clamped = volume.clamp(0.0, 1.0);
        if let Ok(mut v) = self.volume.lock() {
            *v = clamped;
        }
        if let Ok(guard) = self.active_control.lock() {
            if let Some(ctrl) = guard.as_ref() {
                if let Ok(mut dsp) = ctrl.dsp.lock() {
                    dsp.set_volume(clamped);
                }
            }
        }
    }

    pub fn set_speed(&self, speed: f32) {
        let clamped = speed.clamp(0.5, 2.0);
        if let Ok(mut s) = self.speed.lock() {
            *s = clamped;
        }
        if let Ok(guard) = self.active_control.lock() {
            if let Some(ctrl) = guard.as_ref() {
                ctrl.commit_speed_change((clamped * 1000.0).round() as u64);
            }
        }
    }

    pub fn set_repeat_one(&self, enabled: bool) {
        self.repeat_one.store(enabled, Ordering::Relaxed);
        if let Ok(guard) = self.active_control.lock() {
            if let Some(ctrl) = guard.as_ref() {
                ctrl.repeat_one.store(enabled, Ordering::Relaxed);
            }
        }
    }

    pub fn set_eq_bands(&self, bands: &[f32]) {
        let mut arr = [0.0_f32; 10];
        for i in 0..10 {
            arr[i] = bands.get(i).copied().unwrap_or(0.0).clamp(-12.0, 12.0);
        }
        if let Ok(mut guard) = self.eq_bands.lock() {
            *guard = arr;
        }
        if let Ok(guard) = self.active_control.lock() {
            if let Some(ctrl) = guard.as_ref() {
                if let Ok(mut dsp) = ctrl.dsp.lock() {
                    dsp.set_eq_bands(&arr);
                }
            }
        }
    }

    pub fn set_eq_preset(&self, preset: &str) {
        self.set_eq_bands(&preset_bands(preset));
    }

    pub fn set_output_gain_db(&self, gain_db: f32) {
        let clean = gain_db.clamp(-6.0, 12.0);
        if let Ok(mut g) = self.output_gain_db.lock() {
            *g = clean;
        }
        if let Ok(guard) = self.active_control.lock() {
            if let Some(ctrl) = guard.as_ref() {
                if let Ok(mut dsp) = ctrl.dsp.lock() {
                    dsp.set_output_gain_db(clean);
                }
            }
        }
    }

    pub fn update_metadata(&self, meta: PlayerTrackMetadata) {
        if let Some(tray) = self.app.tray_by_id("melune-tray") {
            let tip = if meta.artist.trim().is_empty() {
                format!("弥音 · MELUNE — {}", meta.title)
            } else {
                format!("弥音 · MELUNE — {} · {}", meta.title, meta.artist)
            };
            let _ = tray.set_tooltip(Some(tip));
        }
        self.send_smtc(SmtcMsg::Metadata {
            title: meta.title,
            artist: meta.artist,
            album: meta.album,
            cover_url: meta.cover_url,
            duration_ms: meta.duration_ms,
        });
    }

    pub fn list_devices(&self) -> Vec<DesktopAudioOutputDevice> {
        let selected = self.preferred_device.lock().ok().and_then(|g| g.clone());
        list_output_devices(selected.as_deref())
    }

    pub fn set_device(&self, device_id: String) -> bool {
        let clean = device_id.trim().to_string();
        if let Ok(mut pref) = self.preferred_device.lock() {
            *pref = if clean.is_empty() { None } else { Some(clean) };
        }
        // Seamless hot-switch if a track is currently active (cached file OR committed progressive stream)
        let active_info = {
            let file_opt = self
                .active_file
                .lock()
                .ok()
                .and_then(|g| g.clone())
                .or_else(|| {
                    self.active_stream
                        .lock()
                        .ok()
                        .and_then(|g| g.as_ref().map(|s| s.best_stable_path()))
                        .filter(|p| p.exists())
                });
            let ctrl_opt = self.active_control.lock().ok().and_then(|g| g.clone());
            let track_idx = self.active_audio_track_index.lock().ok().and_then(|g| *g);
            match (file_opt, ctrl_opt) {
                (Some(path), Some(ctrl)) => Some((
                    path,
                    track_idx,
                    ctrl.current_position_ms(),
                    ctrl.duration_ms.load(Ordering::Relaxed),
                    ctrl.playing.load(Ordering::Relaxed),
                )),
                _ => None,
            }
        };
        if let Some((path, track_idx, pos, dur, was_playing)) = active_info {
            let seq = self.track_seq.load(Ordering::Relaxed);
            self.start_file_playback(path, track_idx, seq, pos, dur, was_playing);
        }
        true
    }

    pub fn snapshot(&self) -> PlayerStateSnapshot {
        let (is_playing, pos, dur) = self
            .active_control
            .lock()
            .ok()
            .and_then(|g| g.clone())
            .map(|c| {
                (
                    c.playing.load(Ordering::Relaxed),
                    c.current_position_ms(),
                    c.duration_ms.load(Ordering::Relaxed),
                )
            })
            .unwrap_or((false, 0, 0));

        PlayerStateSnapshot {
            is_playing,
            is_buffering: self.is_buffering.load(Ordering::Relaxed),
            current_time_ms: pos,
            duration_ms: dur,
            volume: *self.volume.lock().unwrap_or_else(|e| e.into_inner()),
            speed: *self.speed.lock().unwrap_or_else(|e| e.into_inner()),
            repeat_one: self.repeat_one.load(Ordering::Relaxed),
            track_seq: self.track_seq.load(Ordering::Relaxed),
        }
    }
}

#[tauri::command]
pub async fn echo_player_load(
    audio: State<'_, Arc<AudioEngineState>>,
    http: State<'_, HttpState>,
    options: PlayerLoadOptions,
) -> Result<(), String> {
    audio.load(&http, options).await
}

#[tauri::command]
pub fn echo_player_play(audio: State<'_, Arc<AudioEngineState>>) {
    audio.play();
}

#[tauri::command]
pub fn echo_player_pause(audio: State<'_, Arc<AudioEngineState>>) {
    audio.pause();
}

#[tauri::command]
pub async fn echo_player_fade_out_pause(
    audio: State<'_, Arc<AudioEngineState>>,
    duration_ms: Option<u32>,
) -> Result<(), String> {
    audio.fade_out_and_pause(duration_ms.unwrap_or(1200)).await;
    Ok(())
}

#[tauri::command]
pub fn echo_player_stop(audio: State<'_, Arc<AudioEngineState>>) {
    audio.stop();
}

#[tauri::command]
pub fn echo_player_seek(audio: State<'_, Arc<AudioEngineState>>, position_ms: u64) {
    audio.seek(position_ms);
}

#[tauri::command]
pub fn echo_player_set_volume(audio: State<'_, Arc<AudioEngineState>>, volume: f32) {
    audio.set_volume(volume);
}

#[tauri::command]
pub fn echo_player_set_speed(audio: State<'_, Arc<AudioEngineState>>, speed: f32) {
    audio.set_speed(speed);
}

#[tauri::command]
pub fn echo_player_set_repeat_one(audio: State<'_, Arc<AudioEngineState>>, enabled: bool) {
    audio.set_repeat_one(enabled);
}

#[tauri::command]
pub fn echo_player_set_eq_preset(audio: State<'_, Arc<AudioEngineState>>, preset: String) {
    audio.set_eq_preset(&preset);
}

#[tauri::command]
pub fn echo_player_set_eq_bands(audio: State<'_, Arc<AudioEngineState>>, bands: Vec<f32>) {
    audio.set_eq_bands(&bands);
}

#[tauri::command]
pub fn echo_player_set_output_gain(audio: State<'_, Arc<AudioEngineState>>, gain_db: f32) {
    audio.set_output_gain_db(gain_db);
}

#[tauri::command]
pub fn echo_player_update_metadata(
    audio: State<'_, Arc<AudioEngineState>>,
    metadata: PlayerTrackMetadata,
) {
    audio.update_metadata(metadata);
}

#[tauri::command]
pub fn echo_player_get_state(audio: State<'_, Arc<AudioEngineState>>) -> PlayerStateSnapshot {
    audio.snapshot()
}

#[tauri::command]
pub async fn echo_player_cache_stats(
    audio: State<'_, Arc<AudioEngineState>>,
) -> Result<AudioCacheStats, String> {
    let eng = Arc::clone(&audio);
    tauri::async_runtime::spawn_blocking(move || eng.cache.stats())
        .await
        .map_err(|e| format!("Cache stats failed: {e}"))
}

#[tauri::command]
pub async fn echo_player_set_cache_max_mb(
    audio: State<'_, Arc<AudioEngineState>>,
    max_mb: u64,
) -> Result<AudioCacheStats, String> {
    let eng = Arc::clone(&audio);
    tauri::async_runtime::spawn_blocking(move || eng.cache.set_max_mb(max_mb))
        .await
        .map_err(|e| format!("Set cache cap failed: {e}"))
}

#[tauri::command]
pub async fn echo_player_is_cached(
    audio: State<'_, Arc<AudioEngineState>>,
    cache_key: String,
) -> Result<CachedResult, String> {
    let eng = Arc::clone(&audio);
    let cached = tauri::async_runtime::spawn_blocking(move || eng.cache.is_cached(&cache_key))
        .await
        .map_err(|e| format!("Cache check failed: {e}"))?;
    Ok(CachedResult { cached })
}

#[tauri::command]
pub async fn echo_player_remove_cached(
    audio: State<'_, Arc<AudioEngineState>>,
    cache_key: String,
) -> Result<RemovedResult, String> {
    let eng = Arc::clone(&audio);
    let removed = tauri::async_runtime::spawn_blocking(move || eng.cache.remove(&cache_key))
        .await
        .map_err(|e| format!("Cache remove failed: {e}"))?;
    Ok(RemovedResult { removed })
}

#[tauri::command]
pub async fn echo_player_clear_cache(
    audio: State<'_, Arc<AudioEngineState>>,
) -> Result<ClearedResult, String> {
    let eng = Arc::clone(&audio);
    let cleared = tauri::async_runtime::spawn_blocking(move || eng.cache.clear())
        .await
        .map_err(|e| format!("Cache clear failed: {e}"))?;
    Ok(ClearedResult { cleared })
}

#[tauri::command]
pub async fn echo_player_list_devices(
    audio: State<'_, Arc<AudioEngineState>>,
) -> Result<Vec<DesktopAudioOutputDevice>, String> {
    let eng = Arc::clone(&audio);
    tauri::async_runtime::spawn_blocking(move || eng.list_devices())
        .await
        .map_err(|e| format!("List devices failed: {e}"))
}

#[tauri::command]
pub async fn echo_player_set_device(
    audio: State<'_, Arc<AudioEngineState>>,
    device_id: String,
) -> Result<OkResult, String> {
    let eng = Arc::clone(&audio);
    let ok = tauri::async_runtime::spawn_blocking(move || eng.set_device(device_id))
        .await
        .map_err(|e| format!("Set device failed: {e}"))?;
    Ok(OkResult { ok })
}
