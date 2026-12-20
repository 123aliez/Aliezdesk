use cpal::{
    traits::{DeviceTrait, HostTrait},
    Device, Host, SupportedStreamConfig,
};
use hbb_common::log;
use std::{ffi::CString, os::raw::c_char};

const DEVICE_NAME: &str = "AliezDesk System Audio";

extern "C" {
    fn AliezStartSystemAudioTap(name: *const c_char) -> bool;
    fn AliezStopSystemAudioTap();
}

// Captures the system mix through a muting process tap (macOS 14.2+), so the Mac
// does not play the sound it streams. None when unavailable; the caller falls back.
pub(super) fn open(host: &Host) -> Option<(Device, SupportedStreamConfig)> {
    let name = CString::new(DEVICE_NAME).ok()?;
    if !unsafe { AliezStartSystemAudioTap(name.as_ptr()) } {
        log::info!("System audio tap unavailable, using ScreenCaptureKit");
        return None;
    }
    let found = host
        .input_devices()
        .ok()
        .and_then(|mut devices| {
            devices.find(|d| d.name().map(|n| n == DEVICE_NAME).unwrap_or(false))
        })
        .and_then(|d| d.default_input_config().ok().map(|c| (d, c)));
    match &found {
        Some((_, config)) => {
            log::info!("Capturing system audio through a muting process tap: {config:?}")
        }
        None => {
            log::warn!("System audio tap device not found, using ScreenCaptureKit");
            stop();
        }
    }
    found
}

pub(super) fn stop() {
    unsafe { AliezStopSystemAudioTap() }
}
