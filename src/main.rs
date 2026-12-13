//! Desktop runner. The Android entry point lives in `src/android.rs`.

fn main() {
    env_logger::Builder::from_env(env_logger::Env::default().default_filter_or("info")).init();
    std::process::exit(tiny_engine::cli::main(std::env::args().skip(1).collect()));
}
