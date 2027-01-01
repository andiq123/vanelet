use std::{
    io::{Read, Write},
    os::{fd::FromRawFd, unix::net::UnixStream},
    thread::sleep,
    time::{Duration, Instant, SystemTime},
};
mod hardware;
use hardware::*;
const TARGET: [Key; 2] = [b"F0Tg\0", b"F1Tg\0"];
const ACTUAL: [Key; 2] = [b"F0Ac\0", b"F1Ac\0"];
unsafe extern "C" {
    fn watch_power() -> bool;
    fn smc_open() -> bool;
    fn model_ok() -> bool;
    fn geteuid() -> u32;
}
fn cool(h: &impl Hardware) -> Result<()> {
    if h.sleeping() {
        return Err("Sleep requested.");
    }
    let mut hot = false;
    for key in [
        b"TCMz\0", b"TCMb\0", b"Tg05\0", b"Tg0S\0", b"Tg0L\0", b"Tg0e\0", b"Tg1U\0", b"Tg1k\0",
        b"Te05\0", b"Te0S\0", b"Tp01\0", b"Tp05\0", b"Tp09\0", b"Tp0D\0", b"Tp0b\0", b"Tp0e\0",
    ] {
        let t = h.read(key);
        if key.starts_with(b"Tp") && (t < 10. || t.is_nan()) {
            continue;
        }
        if !(10.0..=150.0).contains(&t) {
            return Err("Unavailable sensor.");
        }
        hot |= t.ceil() >= 90.;
    }
    if hot {
        return Err("Thermal cutoff.");
    }
    Ok(())
}
fn floor(h: &impl Hardware) -> Result<i32> {
    if h.read(b"FNum\0") != 2. || !automatic(h) {
        return Err("Both fans must start in automatic mode.");
    }
    if [b"F0Mn\0", b"F1Mn\0"].iter().any(|&k| h.read(k) != 2317.)
        || [b"F0Mx\0", b"F1Mx\0"].iter().any(|&k| h.read(k) != 7826.)
    {
        return Err("Unexpected fan limits.");
    }
    let mut low = 2317;
    for k in [ACTUAL, TARGET].concat() {
        let v = h.read(k);
        if !(0.0..=7826.).contains(&v) {
            return Err("Invalid RPM reading.");
        }
        low = low.max(v.ceil() as i32);
    }
    cool(h)?;
    Ok(low)
}
fn apply(h: &mut impl Hardware, rpm: i32, low: i32) -> Result<()> {
    if !(low..=7826).contains(&rpm) {
        return Err("Target outside the session limits.");
    }
    for i in 0..2 {
        if h.read(MODE[i]) != 1. || !h.write(TARGET[i], rpm) {
            return Err("Fan target rejected.");
        }
    }
    Ok(())
}

// Limit live changes only. Recovery never passes through this ramp.
fn ramp(current: i32, requested: i32, low: i32) -> Result<i32> {
    if !(low..=7826).contains(&requested) {
        return Err("Target outside the session limits.");
    }
    Ok(requested.clamp(current - 300, current + 500))
}

// A negative heartbeat can only maintain an already verified Smart maximum.
// It is never a valid startup request or a speed to write to the SMC.
const HOLD_MAX: i32 = -7826;
fn running_temperature(h: &impl Hardware, rpm: i32) -> Result<bool> {
    match cool(h) {
        Ok(()) => Ok(false),
        Err("Thermal cutoff.")
            if rpm == 7826
                && (0..2).all(|i| {
                    h.read(MODE[i]) == 1.
                        && h.read(TARGET[i]) == 7826.
                        && (7044.0..=8200.0).contains(&h.read(ACTUAL[i]))
                }) =>
        {
            Ok(true)
        }
        Err(error) => Err(error),
    }
}

fn session(h: &mut impl Hardware, mut heartbeat: impl FnMut() -> Result<i32>) -> Result<()> {
    let low = floor(h)?;
    let mut rpm = heartbeat()?;
    if !(low..=7826).contains(&rpm) {
        return Err("Increase target above current automatic speed.");
    }
    cool(h)?;
    let run = (|| {
        let direct = h.write(MODE[0], 1) && h.read(MODE[0]) == 1.;
        if !direct {
            // Some models need a shared override before per-fan mode is writable.
            if !automatic(h) {
                return Err("Unexpected mode after first write.");
            }
            for attempt in 0..5 {
                let accepted = h.write(FLAG, 1);
                h.wait();
                cool(h)?;
                rpm = heartbeat()?;
                if h.read(FLAG) == 1. {
                    break;
                }
                if attempt == 4 {
                    return Err(if accepted {
                        "Ftst did not stay enabled."
                    } else {
                        "Ftst write rejected."
                    });
                }
            }
            for _ in 0..11 {
                h.wait();
                cool(h)?;
                rpm = heartbeat()?;
                if h.read(FLAG) != 1. {
                    return Err("Shared override released.");
                }
            }
        }
        let expected_flag = if direct { 0. } else { 1. };
        for i in 0..2 {
            if !(i == 0 && direct) {
                for attempt in 0..6 {
                    if h.write(MODE[i], 1) && h.read(MODE[i]) == 1. {
                        break;
                    }
                    if direct || attempt == 5 {
                        return Err("Fan mode rejected.");
                    }
                    h.wait();
                    cool(h)?;
                    rpm = heartbeat()?;
                    if h.read(FLAG) != expected_flag {
                        return Err("Override interrupted.");
                    }
                }
            }
            if !(low..=7826).contains(&rpm) || !h.write(TARGET[i], rpm) {
                return Err("Fan target rejected.");
            }
        }
        // The slider may have moved during a mode retry for fan 2.
        apply(h, rpm, low)?;
        let mut slow_since = [None, None];
        loop {
            h.wait();
            let hot = running_temperature(h, rpm)?;
            if h.read(FLAG) != expected_flag {
                return Err("Override interrupted.");
            }
            for i in 0..2 {
                let actual = h.read(ACTUAL[i]);
                if h.read(MODE[i]) != 1.
                    || !((h.read(TARGET[i]) - rpm as f64).abs() <= 1.)
                    || !(0.0..=8200.).contains(&actual)
                {
                    return Err("Fan feedback changed unexpectedly.");
                }
                if actual < rpm as f64 * 0.8 {
                    if slow_since[i]
                        .get_or_insert_with(Instant::now)
                        .elapsed()
                        .as_secs()
                        >= 6
                    {
                        return Err("Fan did not reach speed.");
                    }
                } else {
                    slow_since[i] = None;
                }
            }
            let request = heartbeat()?;
            let still_hot = running_temperature(h, rpm)?;
            if hot || still_hot {
                if request != HOLD_MAX {
                    return Err("Thermal cutoff.");
                }
                continue;
            }
            if request == HOLD_MAX && rpm == 7826 {
                continue;
            }
            let next = ramp(rpm, request, low)?;
            if next != rpm {
                apply(h, next, low)?;
                rpm = next;
            }
        }
    })();
    restore(h)?;
    run
}

fn main() -> Result<()> {
    if !unsafe { geteuid() == 0 && model_ok() && smc_open() } {
        return Err("Requires administrator access on Mac16,8.");
    }
    // The supervisor passes only the authenticated, dedicated socket as stdin.
    let mut ui = unsafe { UnixStream::from_raw_fd(0) };
    ui.set_read_timeout(Some(Duration::from_secs(2)))
        .map_err(|_| "Cannot set timeout.")?;
    if !unsafe { watch_power() } {
        return Err("Power notifications unavailable.");
    }
    let mut previous = SystemTime::now();
    let mut request = |event: u8, armed: bool| -> Result<i32> {
        let mut buf = [0; 4];
        ui.write_all(&[event])
            .and_then(|_| ui.read_exact(&mut buf))
            .map_err(|_| "Window disconnected.")?;
        let gap = previous.elapsed();
        previous = SystemTime::now();
        std::io::stdout()
            .write_all(if armed { b"." } else { b"-" })
            .and_then(|_| std::io::stdout().flush())
            .map_err(|_| "Supervisor disconnected.")?;
        if armed && gap.map_or(true, |d| d > Duration::from_secs(2)) {
            return Err("Heartbeat missed.");
        }
        Ok(i32::from_ne_bytes(buf))
    };
    let mut event = b'?';
    loop {
        let sleeping = unsafe { sleep_requested(true) };
        let rpm = request(if sleeping { b'S' } else { event }, false)?;
        event = b'?';
        if rpm == 0 || sleeping {
            sleep(TICK);
            continue;
        }
        let result = session(&mut Mac, || {
            let value = request(b'?', true)?;
            if value == 0 {
                return Err("Automatic requested.");
            }
            Ok(value)
        });
        if !automatic(&Mac) {
            return Err("Automatic mode unconfirmed.");
        }
        event = match result {
            Err("Automatic requested.") => b'A',
            Err("Sleep requested.") => b'S',
            Err("Thermal cutoff.") => b'T',
            Err("Heartbeat missed.") => b'S',
            _ => b'!',
        };
    }
}

#[cfg(test)]
mod tests;
