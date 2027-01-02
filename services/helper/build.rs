fn main() {
    let core_sha256 = std::env::var("CORE_SHA256").unwrap_or_default();
    let wintun_sha256 = std::env::var("WINTUN_SHA256").unwrap_or_default();
    let core_name = std::env::var("CORE_NAME").unwrap_or_else(|_| "MyntraCore.exe".to_string());
    println!("cargo:rustc-check-cfg=cfg(concord_edition)");
    match core_name.trim_end_matches(".exe") {
        "mynthe" => println!("cargo:rustc-cfg=concord_edition"),
        "MyntraCore" => {}
        _ => panic!("CORE_NAME={core_name} names the Core of no edition"),
    }
    println!("cargo:rustc-env=CORE_SHA256={}", core_sha256);
    println!("cargo:rustc-env=WINTUN_SHA256={}", wintun_sha256);
    println!("cargo:rustc-env=CORE_NAME={}", core_name);
    println!("cargo:rerun-if-env-changed=CORE_SHA256");
    println!("cargo:rerun-if-env-changed=WINTUN_SHA256");
    println!("cargo:rerun-if-env-changed=CORE_NAME");
}
