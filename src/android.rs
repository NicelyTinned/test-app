use crate::{engine::Engine, platform, storage::Storage, vfs::Vfs};
use winit::platform::android::{EventLoopBuilderExtAndroid, activity::AndroidApp};

#[unsafe(no_mangle)]
fn android_main(app: AndroidApp) {
    android_logger::init_once(
        android_logger::Config::default().with_tag("tiny-engine").with_max_level(log::LevelFilter::Info),
    );
    std::panic::set_hook(Box::new(|info| log::error!("panic: {info}")));
    log::info!("tiny-engine {} starting", env!("CARGO_PKG_VERSION"));

    let data_path = app.internal_data_path();
    let event_loop = winit::event_loop::EventLoop::builder().with_android_app(app).build().expect("event loop");
    // `Embedded`: the game in `game/` is compiled into the library.
    // Saves live in the app's private data directory.
    let storage = match data_path {
        Some(dir) => Storage::with_dir(dir.join("saves")),
        None => Storage::in_memory(),
    };
    let engine = Engine::with_storage(Vfs::embedded(), storage);
    if let Err(e) = platform::run(event_loop, engine) {
        log::error!("fatal: {e}");
    }
}
