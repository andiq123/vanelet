// Read-only UI sampling. The privileged worker checks its own sensors and limits.
mod curve;
mod temperature_keys;
use std::ffi::c_char;

#[repr(C)]
pub struct Telemetry {
    speeds: [i32; 2],
    targets: [i32; 2],
    peak: i32,
    cpu: i32,
    gpu: i32,
    leader: *const c_char,
    key: *const c_char,
    missing: *const c_char,
    automatic: bool,
    manual: bool,
}

#[no_mangle]
pub extern "C" fn sample_telemetry(read_key: extern "C" fn(*const c_char) -> f64) -> Telemetry {
    let read = |key: &'static [u8; 5]| read_key(key.as_ptr().cast());
    let rpm = |key| {
        let v = read(key);
        if (0.0..=10000.0).contains(&v) {
            v.ceil() as i32
        } else {
            -1
        }
    };
    let mut result = Telemetry {
        speeds: [rpm(b"F0Ac\0"), rpm(b"F1Ac\0")],
        targets: [rpm(b"F0Tg\0"), rpm(b"F1Tg\0")],
        peak: -1,
        cpu: -1,
        gpu: -1,
        leader: c"—".as_ptr(),
        key: c"—".as_ptr(),
        missing: std::ptr::null(),
        automatic: false,
        manual: false,
    };
    let mut best = -1.;
    let mut winner = b"\0\0\0\0\0";
    for key in temperature_keys::TEMPERATURES {
        let t = read(key);
        // Idle performance cores report a placeholder, not a measured temperature.
        if key[1] == b'p' && (t == 40. || t < 10. || t.is_nan()) {
            continue;
        }
        if !(10.0..=150.).contains(&t) {
            if result.missing.is_null() {
                result.missing = key.as_ptr().cast();
            }
            continue;
        }
        let degrees = t.ceil() as i32;
        let label = match key[1] {
            b'e' | b'p' => {
                result.cpu = result.cpu.max(degrees);
                if key[1] == b'e' {
                    c"CPU E"
                } else {
                    c"CPU P"
                }
            }
            b'g' => {
                result.gpu = result.gpu.max(degrees);
                c"GPU"
            }
            _ => c"Chip",
        };
        if t > best || (t == best && key < winner) {
            best = t;
            winner = key;
            result.peak = degrees;
            result.key = key.as_ptr().cast();
            result.leader = label.as_ptr();
        }
    }
    let modes = [read(b"F0Md\0"), read(b"F1Md\0")];
    result.automatic = read(b"Ftst\0") == 0. && modes.iter().all(|&m| m == 0. || m == 3.);
    result.manual = modes == [1., 1.];
    result
}
