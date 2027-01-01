use super::*;
use std::collections::HashMap;
#[derive(Default)]
struct Fake {
    values: HashMap<Key, i32>,
    reject: Option<Key>,
    stuck: bool,
    direct: bool,
    sleep_after_target: bool,
    heat_after_target: bool,
}
impl Hardware for Fake {
    fn sleeping(&self) -> bool {
        self.sleep_after_target && self.values.contains_key(TARGET[1])
    }
    fn wait(&self) {}
    fn read(&self, k: Key) -> f64 {
        if self.heat_after_target && k == b"TCMz\0" && self.values.contains_key(TARGET[1]) {
            return 100.;
        }
        if let Some(v) = self.values.get(k) {
            return *v as f64;
        }
        match k {
            b"FNum\0" => 2.,
            b"F0Mx\0" | b"F1Mx\0" => 7826.,
            b"F0Mn\0" | b"F1Mn\0" => 2317.,
            b"F0Ac\0" | b"F1Ac\0" | b"F0Tg\0" | b"F1Tg\0" => 3000.,
            _ if k[0] == b'T' => 65.,
            _ => 0.,
        }
    }
    fn write(&mut self, k: Key, v: i32) -> bool {
        if !self.direct && MODE.contains(&k) && v == 1 && self.read(FLAG) == 0. {
            return false;
        }
        if Some(k) == self.reject || (v == 0 && self.stuck) {
            return false;
        }
        self.values.insert(k, v);
        true
    }
}
#[test]
fn disconnect_at_every_phase() {
    for stop in 1..17 {
        let mut h = Fake::default();
        let mut n = 0;
        let result = session(&mut h, || {
            n += 1;
            if n == stop {
                Err("closed")
            } else {
                Ok(3800)
            }
        });
        assert_eq!(result, Err("closed"));
        assert!(automatic(&h));
        if stop > 13 {
            assert_eq!(h.read(TARGET[1]), 3800.);
        }
    }
}
#[test]
fn sleep_during_manual_mode() {
    let mut h = Fake {
        direct: true,
        ..Default::default()
    };
    h.sleep_after_target = true;
    assert_eq!(session(&mut h, || Ok(3800)), Err("Sleep requested."));
    assert!(automatic(&h));
}
#[test]
fn direct_mode_leaves_shared_flag_alone() {
    let mut h = Fake {
        direct: true,
        ..Default::default()
    };
    let mut n = 0;
    let _ = session(&mut h, || {
        n += 1;
        if n > 1 {
            Err("closed")
        } else {
            Ok(3800)
        }
    });
    assert!(automatic(&h));
    assert_eq!(h.read(TARGET[1]), 3800.);
    assert!(!h.values.contains_key(FLAG));
}
#[test]
fn failed_writes_recover() {
    for key in [FLAG, MODE[0], MODE[1], TARGET[0], TARGET[1]] {
        let mut h = Fake {
            reject: Some(key),
            ..Default::default()
        };
        assert!(session(&mut h, || Ok(3500)).is_err());
        assert!(automatic(&h));
    }
}
#[test]
fn reject_bad_inputs_without_writes() {
    for rpm in [0, 2999, 7827, i32::MAX] {
        let mut h = Fake::default();
        assert!(session(&mut h, || Ok(rpm)).is_err());
        assert!(h.values.is_empty());
    }
    for (key, value) in [(FLAG, 1), (MODE[1], 1), (b"TCMz\0", 90), (b"Tg05\0", 0)] {
        let mut h = Fake::default();
        h.values.insert(key, value);
        assert!(session(&mut h, || Ok(4000)).is_err());
        assert_eq!(h.values.len(), 1);
    }
}
#[test]
fn extra_sensors_guard_every_mode() {
    let mut h = Fake::default();
    h.values.insert(b"Tp01\0", 2);
    assert!(cool(&h).is_ok());
    for key in [b"Tp01\0", b"Te05\0", b"Tg1k\0"] {
        h.values.insert(key, 90);
        assert!(cool(&h).is_err());
        h.values.remove(key);
    }
}
#[test]
fn idle_macos_mode_needs_no_reset() {
    let mut h = Fake::default();
    for key in MODE {
        h.values.insert(key, 3);
    }
    for key in [ACTUAL, TARGET].concat() {
        h.values.insert(key, 0);
    }
    assert_eq!(floor(&h), Ok(2317));
    assert!(restore(&mut h).is_ok());
    assert_eq!(h.read(MODE[0]), 3.);
    h.values.insert(FLAG, 1);
    assert!(!automatic(&h));
    restore(&mut h).unwrap();
    assert_eq!(h.read(MODE[1]), 3.);
}
#[test]
fn live_ramp_and_limits() {
    assert_eq!(ramp(3500, 7000, 3000), Ok(4000));
    assert_eq!(ramp(7000, 3500, 3000), Ok(6700));
    assert_eq!(ramp(3600, 3512, 3000), Ok(3512));
    assert!(ramp(3500, 0, 3000).is_err());
    assert!(ramp(3500, 7827, 3000).is_err());
}
#[test]
fn extended_session_stops_only_on_disconnect() {
    let mut h = Fake::default();
    let mut count = 0;
    let result = session(&mut h, || {
        count += 1;
        if count > 14400 {
            Err("closed")
        } else {
            Ok(3500)
        }
    });
    assert_eq!(result, Err("closed"));
    assert!(automatic(&h));
}
#[test]
fn changes_and_recovery_failure() {
    let mut h = Fake::default();
    let mut n = 0;
    let _ = session(&mut h, || {
        n += 1;
        match n {
            14 => Ok(4500),
            15 => Ok(4500),
            16 => Ok(2600),
            _ => Ok(3500),
        }
    });
    assert!(automatic(&h));
    assert_eq!(h.read(TARGET[0]), 4500.);
    h.write(FLAG, 1);
    h.stuck = true;
    assert!(restore(&mut h).is_err());
}

#[test]
fn sensor_failure_takes_priority_over_thermal_resume() {
    let mut h = Fake::default();
    h.values.insert(b"TCMz\0", 90);
    assert_eq!(cool(&h), Err("Thermal cutoff."));
    h.values.insert(b"Tg05\0", 0);
    assert_eq!(cool(&h), Err("Unavailable sensor."));
}

#[test]
fn heat_only_allows_an_existing_verified_maximum() {
    for (speed, request, expected) in [
        (7826, HOLD_MAX, "closed"),
        (7826, 7826, "Thermal cutoff."),
        (7826, 5000, "Thermal cutoff."),
        (7043, HOLD_MAX, "Thermal cutoff."),
    ] {
        let mut h = Fake {
            direct: true,
            heat_after_target: true,
            ..Default::default()
        };
        h.values.insert(ACTUAL[0], 7800);
        h.values.insert(ACTUAL[1], speed);
        let mut n = 0;
        let result = session(&mut h, || {
            n += 1;
            match n {
                1 => Ok(7826),
                2..=4 => Ok(request),
                _ => Err("closed"),
            }
        });
        assert_eq!(result, Err(expected));
        assert!(automatic(&h));
        assert_eq!(h.read(TARGET[0]), 7826.);
        if expected == "closed" {
            assert_eq!(n, 5);
        }
    }
}

#[test]
fn maximum_cannot_start_hot_or_mask_sensor_failures() {
    for request in [HOLD_MAX, 7826] {
        let mut h = Fake::default();
        h.values.insert(b"TCMz\0", 100);
        assert!(session(&mut h, || Ok(request)).is_err());
        assert_eq!(h.values.len(), 1);
    }
    let mut h = Fake::default();
    for i in 0..2 {
        h.values.insert(ACTUAL[i], 7800);
        h.values.insert(MODE[i], 1);
        h.values.insert(TARGET[i], 7826);
    }
    h.values.insert(b"TCMz\0", 100);
    assert_eq!(running_temperature(&h, 7826), Ok(true));
    h.values.insert(TARGET[1], 5000);
    assert!(running_temperature(&h, 7826).is_err());
    h.values.insert(TARGET[1], 7826);
    h.values.insert(b"Te05\0", 0);
    assert_eq!(running_temperature(&h, 7826), Err("Unavailable sensor."));
}
