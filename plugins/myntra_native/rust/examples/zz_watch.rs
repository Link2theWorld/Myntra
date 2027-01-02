use std::time::{Duration, Instant};
fn main() {
    let secs: u64 = std::env::args().nth(1).unwrap().parse().unwrap();
    myntra_native::base::journal::install();
    myntra_native::base::journal::listen(|line| {
        println!("log {} {}", line.level, line.text);
        true
    });
    let start = Instant::now();
    if let Some(own) = std::env::args().nth(2) {
        myntra_native::network::set_own_tunnel(Some(own));
    }
    myntra_native::network::listen(move |moment| {
        println!("{:?} {:?} {moment:?}", std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap(), start.elapsed());
        true
    });
    std::thread::sleep(Duration::from_secs(secs));
    let mut usage: libc::rusage = unsafe { std::mem::zeroed() };
    unsafe { libc::getrusage(libc::RUSAGE_SELF, &mut usage) };
    println!(
        "cpu user {}us sys {}us",
        usage.ru_utime.tv_sec * 1_000_000 + i64::from(usage.ru_utime.tv_usec),
        usage.ru_stime.tv_sec * 1_000_000 + i64::from(usage.ru_stime.tv_usec)
    );
}
