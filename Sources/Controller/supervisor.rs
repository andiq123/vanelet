// The supervisor is the only launchd entry point. It also owns the independent
// recovery connection if the worker dies while the fans are overridden.
use std::{
    fs::OpenOptions,
    io::{Read, Write},
    os::{
        fd::{AsRawFd, FromRawFd, OwnedFd},
        unix::fs::OpenOptionsExt,
    },
    process::{Command, Stdio},
};
mod hardware;
use hardware::{automatic, restore, Mac, Result};

unsafe extern "C" {
    fn start_listener() -> bool;
    fn next_client() -> i32;
    fn session_done();
    fn pulse_ready(fd: i32) -> bool;
    fn geteuid() -> u32;
    fn smc_open() -> bool;
    fn model_ok() -> bool;
}

// The signed release embeds its signed worker to avoid executing a mutable
// path in /Applications as root. Keep the copy until exit so macOS can
// complete its asynchronous signature assessment before cleanup.
struct WorkerFile(String);
impl Drop for WorkerFile {
    fn drop(&mut self) {
        let _ = std::fs::remove_file(&self.0);
    }
}
fn spawn_worker(socket: OwnedFd) -> std::io::Result<(std::process::Child, WorkerFile)> {
    let path = format!("/private/var/run/vanelet-worker-{}", std::process::id());
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o700)
        .open(&path)?;
    let worker = WorkerFile(path);
    file.write_all(include_bytes!(env!("VANELET_WORKER")))?;
    drop(file);
    let child = Command::new(&worker.0)
        .env_clear()
        .stdin(Stdio::from(socket))
        .stdout(Stdio::piped())
        .spawn()?;
    Ok((child, worker))
}

fn supervise(socket: OwnedFd) -> Result<()> {
    if !automatic(&Mac) {
        return Err("External control detected.");
    }
    let (mut child, _worker) = spawn_worker(socket).map_err(|_| "Cannot start fan worker.")?;
    let mut pulses = child.stdout.take().unwrap();
    let mut armed = false;
    let mut pulse = [0];
    while unsafe { pulse_ready(pulses.as_raw_fd()) } && pulses.read_exact(&mut pulse).is_ok() {
        armed = pulse[0] == b'.';
    }
    if child.try_wait().ok().flatten().is_none() {
        let _ = child.kill();
    }
    let _ = child.wait();
    if armed {
        restore(&mut Mac)?;
    }
    Ok(())
}

fn main() -> Result<()> {
    if !unsafe { geteuid() == 0 && model_ok() && smc_open() && start_listener() } {
        return Err("Cannot start Vanelet service.");
    }
    loop {
        let fd = unsafe { next_client() };
        if fd < 0 {
            return Ok(());
        }
        let socket = unsafe { OwnedFd::from_raw_fd(fd) };
        if let Err(message) = supervise(socket) {
            eprintln!("{message}");
        }
        unsafe { session_done() }
    }
}
