use crate::{engine::Engine, platform, vfs::Vfs};
use winit::platform::android::{EventLoopBuilderExtAndroid, activity::AndroidApp};

#[unsafe(no_mangle)]
fn android_main(app: AndroidApp) {
    android_logger::init_once(
        android_logger::Config::default().with_tag("tiny-engine").with_max_level(log::LevelFilter::Info),
    );
    std::panic::set_hook(Box::new(|info| log::error!("panic: {info}")));
    log::info!("tiny-engine {} starting", env!("CARGO_PKG_VERSION"));

    let event_loop = winit::event_loop::EventLoop::builder().with_android_app(app).build().expect("event loop");
    // `Embedded`: the game in `game/` is compiled into the library.
    if let Err(e) = platform::run(event_loop, Engine::new(Vfs::embedded())) {
        log::error!("fatal: {e}");
    }
}
