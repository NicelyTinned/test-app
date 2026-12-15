//! Window + GPU glue (winit + wgpu) for desktop and Android.
//!
//! Android lifecycle: the native window is destroyed on `suspended` and a new
//! one arrives on `resumed`. The wgpu device, renderer and every texture
//! survive; only the window and surface are recreated.

use crate::{
    engine::Engine,
    gfx::renderer::Renderer,
    input::Phase,
};
use std::{sync::Arc, time::Instant};
use winit::{
    application::ApplicationHandler,
    dpi::LogicalSize,
    event::{ElementState, MouseButton, TouchPhase, WindowEvent},
    event_loop::{ActiveEventLoop, ControlFlow, EventLoop},
    keyboard::{KeyCode, PhysicalKey},
    window::{Window, WindowId},
};

struct Gpu {
    instance: wgpu::Instance,
    adapter: wgpu::Adapter,
    renderer: Renderer,
}

struct Display {
    window: Arc<Window>,
    surface: wgpu::Surface<'static>,
    config: wgpu::SurfaceConfiguration,
}

struct App {
    engine: Engine,
    gpu: Option<Gpu>,
    display: Option<Display>,
    last_frame: Instant,
    mouse: (f32, f32),
    mouse_down: bool,
    failed: Option<String>,
}

pub fn run(event_loop: EventLoop<()>, engine: Engine) -> Result<(), String> {
    event_loop.set_control_flow(ControlFlow::Wait);
    let mut app = App {
        engine,
        gpu: None,
        display: None,
        last_frame: Instant::now(),
        mouse: (0.0, 0.0),
        mouse_down: false,
        failed: None,
    };
    event_loop.run_app(&mut app).map_err(|e| e.to_string())?;
    match app.failed {
        Some(e) => Err(e),
        None => Ok(()),
    }
}

impl App {
    fn fail(&mut self, event_loop: &ActiveEventLoop, msg: String) {
        log::error!("{msg}");
        self.failed = Some(msg);
        event_loop.exit();
    }

    fn create_display(&mut self, event_loop: &ActiveEventLoop) -> Result<(), String> {
        let cfg = self.engine.config();
        let attrs = Window::default_attributes()
            .with_title(cfg.title.clone())
            .with_inner_size(LogicalSize::new(cfg.width as f64, cfg.height as f64));
        let window = Arc::new(event_loop.create_window(attrs).map_err(|e| format!("create window: {e}"))?);

        if self.gpu.is_none() {
            let instance = wgpu::Instance::new(wgpu::InstanceDescriptor::new_with_display_handle_from_env(Box::new(
                event_loop.owned_display_handle(),
            )));
            let surface = instance.create_surface(window.clone()).map_err(|e| format!("create surface: {e}"))?;
            let adapter = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
                compatible_surface: Some(&surface),
                ..Default::default()
            }))
            .map_err(|e| format!("no suitable GPU adapter: {e}"))?;
            log::info!("GPU: {:?}", adapter.get_info());

            // Downlevel limits keep us compatible with GLES-only devices;
            // raise texture size to what the adapter supports.
            let mut limits = wgpu::Limits::downlevel_defaults();
            limits.max_texture_dimension_2d = adapter.limits().max_texture_dimension_2d.min(8192);
            let (device, queue) = pollster::block_on(adapter.request_device(&wgpu::DeviceDescriptor {
                label: Some("tiny-engine"),
                required_limits: limits,
                ..Default::default()
            }))
            .map_err(|e| format!("request device: {e}"))?;

            let format = pick_format(&surface.get_capabilities(&adapter));
            let renderer = Renderer::new(device, queue, format);
            self.engine.shared().assets.borrow_mut().max_size = renderer.max_texture_size();
            self.gpu = Some(Gpu { instance, adapter, renderer });
            self.display = Some(self.configure(window, surface)?);
        } else {
            let gpu = self.gpu.as_ref().unwrap();
            let surface = gpu.instance.create_surface(window.clone()).map_err(|e| format!("create surface: {e}"))?;
            self.display = Some(self.configure(window, surface)?);
        }
        Ok(())
    }

    fn configure(&mut self, window: Arc<Window>, surface: wgpu::Surface<'static>) -> Result<Display, String> {
        let gpu = self.gpu.as_mut().unwrap();
        let caps = surface.get_capabilities(&gpu.adapter);
        let format = pick_format(&caps);
        let vsync = self.engine.config().vsync;
        let present_mode = if vsync {
            wgpu::PresentMode::Fifo
        } else {
            [wgpu::PresentMode::Mailbox, wgpu::PresentMode::Immediate]
                .into_iter()
                .find(|m| caps.present_modes.contains(m))
                .unwrap_or(wgpu::PresentMode::Fifo)
        };
        let size = window.inner_size();
        let config = wgpu::SurfaceConfiguration {
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT,
            format,
            width: size.width.max(1),
            height: size.height.max(1),
            present_mode,
            desired_maximum_frame_latency: 2,
            alpha_mode: caps.alpha_modes.first().copied().unwrap_or(wgpu::CompositeAlphaMode::Auto),
            view_formats: vec![],
            color_space: wgpu::SurfaceColorSpace::Auto,
        };
        surface.configure(gpu.renderer.device(), &config);
        self.sync_window(&window);
        Ok(Display { window, surface, config })
    }

    fn sync_window(&mut self, window: &Window) {
        let scale = window.scale_factor() as f32;
        let size = window.inner_size();
        self.engine.set_window(size.width as f32 / scale, size.height as f32 / scale, scale);
    }

    fn redraw(&mut self, event_loop: &ActiveEventLoop) {
        let now = Instant::now();
        let dt = now.duration_since(self.last_frame).as_secs_f32();
        self.last_frame = now;

        let (Some(gpu), Some(display)) = (self.gpu.as_mut(), self.display.as_mut()) else { return };

        self.engine.frame(dt);
        if self.engine.should_quit() {
            event_loop.exit();
            return;
        }

        let shared = self.engine.shared().clone();
        gpu.renderer.upload_pending(&mut shared.assets.borrow_mut());

        use wgpu::CurrentSurfaceTexture as C;
        let frame = match display.surface.get_current_texture() {
            C::Success(f) | C::Suboptimal(f) => f,
            C::Outdated | C::Lost => {
                display.surface.configure(gpu.renderer.device(), &display.config);
                display.window.request_redraw();
                return;
            }
            C::Timeout | C::Occluded | C::Validation => {
                display.window.request_redraw();
                return;
            }
        };
        let view = frame.texture.create_view(&Default::default());
        let win = shared.window.get();
        gpu.renderer.render(
            &view,
            display.config.format,
            (win.phys_width as u32, win.phys_height as u32),
            &shared.draw.borrow(),
            &shared.shaders.borrow(),
        );
        display.window.pre_present_notify();
        gpu.renderer.present(frame);
        display.window.request_redraw();
    }

    fn pointer(&mut self, phase: Phase, id: u64, px: f64, py: f64, scale: f64) {
        self.engine.pointer_event(phase, id, (px / scale) as f32, (py / scale) as f32);
    }
}

/// Prefer a non-sRGB format: game colours are authored in sRGB and blended
/// in gamma space, exactly like most 2D engines.
fn pick_format(caps: &wgpu::SurfaceCapabilities) -> wgpu::TextureFormat {
    caps.formats.iter().copied().find(|f| f.remove_srgb_suffix() == *f).unwrap_or(caps.formats[0])
}

impl ApplicationHandler for App {
    fn resumed(&mut self, event_loop: &ActiveEventLoop) {
        if self.display.is_some() {
            return;
        }
        if let Err(e) = self.create_display(event_loop) {
            return self.fail(event_loop, e);
        }
        self.engine.start();
        self.last_frame = Instant::now();
        event_loop.set_control_flow(ControlFlow::Poll);
        if let Some(d) = &self.display {
            d.window.request_redraw();
        }
    }

    fn suspended(&mut self, event_loop: &ActiveEventLoop) {
        // Android destroys the native window here; drop surface before window.
        self.display = None;
        event_loop.set_control_flow(ControlFlow::Wait);
    }

    fn window_event(&mut self, event_loop: &ActiveEventLoop, _id: WindowId, event: WindowEvent) {
        let scale = self.display.as_ref().map(|d| d.window.scale_factor()).unwrap_or(1.0);
        match event {
            WindowEvent::CloseRequested => event_loop.exit(),
            WindowEvent::Resized(size) => {
                if let (Some(gpu), Some(d)) = (self.gpu.as_ref(), self.display.as_mut()) {
                    if size.width > 0 && size.height > 0 {
                        d.config.width = size.width;
                        d.config.height = size.height;
                        d.surface.configure(gpu.renderer.device(), &d.config);
                    }
                    let w = d.window.clone();
                    self.sync_window(&w);
                }
            }
            WindowEvent::ScaleFactorChanged { .. } => {
                if let Some(w) = self.display.as_ref().map(|d| d.window.clone()) {
                    self.sync_window(&w);
                }
            }
            WindowEvent::RedrawRequested => self.redraw(event_loop),
            WindowEvent::Touch(t) => {
                let phase = match t.phase {
                    TouchPhase::Started => Phase::Down,
                    TouchPhase::Moved => Phase::Move,
                    TouchPhase::Ended => Phase::Up,
                    TouchPhase::Cancelled => Phase::Cancel,
                };
                // Touch ids start at 0; the mouse owns id 0, so offset touches.
                self.pointer(phase, t.id + 1, t.location.x, t.location.y, scale);
            }
            WindowEvent::MouseWheel { delta, .. } => {
                use winit::event::MouseScrollDelta::{LineDelta, PixelDelta};
                let (dx, dy) = match delta {
                    LineDelta(x, y) => (x, y),
                    PixelDelta(p) => ((p.x / 40.0) as f32, (p.y / 40.0) as f32),
                };
                self.engine.wheel(dx, dy);
            }
            WindowEvent::CursorMoved { position, .. } => {
                self.mouse = (position.x as f32, position.y as f32);
                self.engine.mouse_move((position.x / scale) as f32, (position.y / scale) as f32);
                if self.mouse_down {
                    self.pointer(Phase::Move, 0, position.x, position.y, scale);
                }
            }
            WindowEvent::MouseInput { state, button: MouseButton::Left, .. } => {
                let (x, y) = (self.mouse.0 as f64, self.mouse.1 as f64);
                match state {
                    ElementState::Pressed => {
                        self.mouse_down = true;
                        self.pointer(Phase::Down, 0, x, y, scale);
                    }
                    ElementState::Released => {
                        self.mouse_down = false;
                        self.pointer(Phase::Up, 0, x, y, scale);
                    }
                }
            }
            WindowEvent::KeyboardInput { event, .. } => {
                if let PhysicalKey::Code(code) = event.physical_key {
                    let down = event.state == ElementState::Pressed;
                    if down && !event.repeat && code == KeyCode::F5 && self.engine.shared().vfs.is_dev() {
                        self.engine.reload();
                    } else if !event.repeat || !down {
                        if let Some(name) = key_name(code) {
                            self.engine.key_event(name, down);
                        }
                    }
                }
            }
            _ => {}
        }
    }
}

/// Script-facing key names (lowercase, stable across platforms).
pub fn key_name(code: KeyCode) -> Option<&'static str> {
    use KeyCode::*;
    Some(match code {
        KeyA => "a", KeyB => "b", KeyC => "c", KeyD => "d", KeyE => "e", KeyF => "f", KeyG => "g",
        KeyH => "h", KeyI => "i", KeyJ => "j", KeyK => "k", KeyL => "l", KeyM => "m", KeyN => "n",
        KeyO => "o", KeyP => "p", KeyQ => "q", KeyR => "r", KeyS => "s", KeyT => "t", KeyU => "u",
        KeyV => "v", KeyW => "w", KeyX => "x", KeyY => "y", KeyZ => "z",
        Digit0 => "0", Digit1 => "1", Digit2 => "2", Digit3 => "3", Digit4 => "4",
        Digit5 => "5", Digit6 => "6", Digit7 => "7", Digit8 => "8", Digit9 => "9",
        ArrowLeft => "left", ArrowRight => "right", ArrowUp => "up", ArrowDown => "down",
        Space => "space", Enter => "enter", Escape => "escape", Tab => "tab", Backspace => "backspace",
        ShiftLeft | ShiftRight => "shift", ControlLeft | ControlRight => "ctrl", AltLeft | AltRight => "alt",
        F1 => "f1", F2 => "f2", F3 => "f3", F4 => "f4", F6 => "f6", F7 => "f7", F8 => "f8",
        F9 => "f9", F10 => "f10", F11 => "f11", F12 => "f12",
        _ => return None,
    })
}
