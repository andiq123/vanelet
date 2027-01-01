use std::{thread::sleep, time::Duration};
pub(crate) type Result<T> = std::result::Result<T, &'static str>;
pub(crate) type Key = &'static [u8; 5];
pub(crate) const FLAG: Key = b"Ftst\0";
pub(crate) const MODE: [Key; 2] = [b"F0Md\0", b"F1Md\0"];
pub(crate) const TICK: Duration = Duration::from_millis(250);
unsafe extern "C" {
    #[cfg(worker)]
    pub(crate) fn sleep_requested(restored: bool) -> bool;
    fn read_key(k: *const u8) -> f64;
    fn set_fan_key(k: *const u8, v: i32) -> bool;
}

pub(crate) trait Hardware {
    fn read(&self, k: Key) -> f64;
    fn write(&mut self, k: Key, v: i32) -> bool;
    #[cfg(worker)]
    fn sleeping(&self) -> bool {
        false
    }
    fn wait(&self) {
        sleep(TICK)
    }
}
pub(crate) struct Mac;
impl Hardware for Mac {
    #[cfg(worker)]
    fn sleeping(&self) -> bool {
        unsafe { sleep_requested(false) }
    }
    fn read(&self, k: Key) -> f64 {
        unsafe { read_key(k.as_ptr()) }
    }
    fn write(&mut self, k: Key, v: i32) -> bool {
        unsafe { set_fan_key(k.as_ptr(), v) }
    }
}

pub(crate) fn automatic(h: &impl Hardware) -> bool {
    h.read(FLAG) == 0. && MODE.iter().all(|&key| matches!(h.read(key), 0.0 | 3.0))
}
pub(crate) fn restore(h: &mut impl Hardware) -> Result<()> {
    for _ in 0..10 {
        if !automatic(h) {
            for k in MODE {
                if !matches!(h.read(k), 0.0 | 3.0) {
                    h.write(k, 0);
                }
            }
            if h.read(FLAG) != 0. {
                h.write(FLAG, 0);
            }
        }
        h.wait();
        if automatic(h) {
            h.wait();
            if automatic(h) {
                return Ok(());
            }
        }
    }
    Err("Automatic recovery unconfirmed. Stop heavy workloads and restart the Mac.")
}
