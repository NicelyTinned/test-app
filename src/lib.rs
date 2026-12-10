use android_activity::{
    AndroidApp,
    MainEvent,
    PollEvent,
};

use std::time::Duration;

#[unsafe(no_mangle)]
fn android_main(app: AndroidApp) {
    println!("Hello from Rust!");

    let mut running = true;

    while running {
        app.poll_events(
            Some(Duration::from_millis(100)),
            |event| {
                if let PollEvent::Main(MainEvent::Destroy) = event {
                    running = false;
                }
            },
        );
    }
}
