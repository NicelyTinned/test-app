//! tiny-engine: a small, fast 2D game engine scripted in Luau.
//!
//! * [`engine::Engine`] runs the game (Luau VM + frame loop), GPU-free.
//! * [`gfx::renderer::Renderer`] draws the recorded frame with wgpu.
//! * [`platform`] glues both to a window (desktop) or the Android activity.

pub mod assets;
pub mod cli;
pub mod config;
pub mod display;
pub mod engine;
pub mod gfx;
pub mod input;
pub mod platform;
pub mod script;
pub mod shared;
pub mod storage;
pub mod vfs;

#[cfg(target_os = "android")]
mod android;

pub use engine::Engine;
pub use vfs::Vfs;
