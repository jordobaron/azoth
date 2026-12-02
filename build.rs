//! Embeds the Windows application icon resource when building on Windows
//! and a resource compiler (`rc.exe` or `windres`) is available.

use std::env;
use std::path::PathBuf;
use std::process::Command;

fn main() {
    println!("cargo:rerun-if-changed=packaging/windows/azoth.rc");
    println!("cargo:rerun-if-changed=packaging/icon/azoth.ico");

    if env::var("CARGO_CFG_TARGET_OS").as_deref() != Ok("windows") {
        return;
    }

    let out_dir = PathBuf::from(env::var("OUT_DIR").expect("OUT_DIR"));
    let rc_src = PathBuf::from("packaging/windows/azoth.rc");
    let icon_dir = PathBuf::from("packaging/icon");

    if env::var("CARGO_CFG_TARGET_ENV").as_deref() == Ok("msvc") {
        let res = out_dir.join("azoth.res");
        let ok = Command::new("rc.exe")
            .args(["/nologo", "/fo"])
            .arg(&res)
            .arg("/i")
            .arg(&icon_dir)
            .arg(&rc_src)
            .status()
            .is_ok_and(|s| s.success());
        if ok {
            println!("cargo:rustc-link-arg-bin=azoth={}", res.display());
        }
    } else {
        let obj = out_dir.join("azoth_res.o");
        let ok = Command::new("windres")
            .arg("--include-dir")
            .arg(&icon_dir)
            .arg(&rc_src)
            .args(["-O", "coff", "-o"])
            .arg(&obj)
            .status()
            .is_ok_and(|s| s.success());
        if ok {
            println!("cargo:rustc-link-arg-bin=azoth={}", obj.display());
        }
    }
}
