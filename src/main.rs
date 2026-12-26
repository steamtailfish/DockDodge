#![deny(unsafe_op_in_unsafe_fn)]

mod geometry;
mod monitor;
mod motion;
mod toolbar;
mod tracker;

#[cfg(target_os = "macos")]
mod macos;

#[cfg(target_os = "macos")]
fn main() {
    macos::run();
}

#[cfg(not(target_os = "macos"))]
fn main() {
    eprintln!("DockDodge requires macOS 13 or later.");
    std::process::exit(1);
}

#[cfg(test)]
mod tests;
