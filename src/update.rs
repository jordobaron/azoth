//! Self-updater backed by GitHub Releases via the `self_update` crate.
//!
//! Checks GitHub Releases on a background thread, verifies GitHub's per-asset
//! SHA-256 digest before replacing the executable in place, and restarts into
//! the updated binary when the user confirms.

use std::path::PathBuf;
use std::sync::atomic::{AtomicU8, Ordering};
use std::sync::mpsc::{self, Receiver};

use self_update::backends::github;
use self_update::update::UpdateStrategy;
use self_update::{Error, Release, ReleaseAsset};

use crate::log;

pub const REPO_OWNER: &str = "jordobaron";
pub const REPO_NAME: &str = "azoth";
const CURRENT_VERSION: &str = env!("CARGO_PKG_VERSION");

/// Include pre-release GitHub releases when running a pre-release build
/// (such as `-alpha` or `-beta`).
fn include_prereleases() -> bool {
    CURRENT_VERSION.contains('-')
}

/// UI-facing state for the Settings → About updater controls.
#[derive(Clone, Debug, Default)]
pub enum UpdateStatus {
    #[default]
    Idle,
    Checking,
    UpToDate,
    Available {
        version: String,
    },
    Downloading {
        version: String,
        progress: u8,
    },
    ReadyToRestart {
        version: String,
    },
    Error(String),
}

impl UpdateStatus {
    pub fn is_busy(&self) -> bool {
        matches!(self, Self::Checking | Self::Downloading { .. })
    }
}

/// Background thread events polled by the workspace.
pub enum UpdateEvent {
    Checked(UpdateStatus),
    DownloadProgress { version: String, progress: u8 },
    Installed { version: String },
    Failed(String),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum PlatformKind {
    Windows,
    LinuxAppImage,
    LinuxTarball,
    MacOs,
}

fn current_platform() -> PlatformKind {
    if cfg!(target_os = "windows") {
        PlatformKind::Windows
    } else if cfg!(target_os = "macos") {
        PlatformKind::MacOs
    } else if running_appimage().is_some() {
        PlatformKind::LinuxAppImage
    } else {
        PlatformKind::LinuxTarball
    }
}

fn running_appimage() -> Option<PathBuf> {
    #[cfg(target_os = "linux")]
    {
        let value = std::env::var_os("APPIMAGE")?;
        if value.is_empty() {
            return None;
        }
        Some(PathBuf::from(value))
    }
    #[cfg(not(target_os = "linux"))]
    {
        None
    }
}

#[cfg(target_os = "macos")]
fn running_inside_app_bundle() -> bool {
    std::env::current_exe().ok().is_some_and(|exe| {
        exe.ancestors().skip(1).any(|a| {
            a.extension()
                .and_then(|e| e.to_str())
                .is_some_and(|e| e.eq_ignore_ascii_case("app"))
        })
    })
}

fn select_asset_for(assets: &[ReleaseAsset], platform: PlatformKind) -> Option<ReleaseAsset> {
    assets
        .iter()
        .find(|asset| {
            let name = asset.name().to_ascii_lowercase();
            match platform {
                PlatformKind::Windows => {
                    name.contains("windows") && name.ends_with(".exe") && !name.contains("setup")
                }
                PlatformKind::LinuxAppImage => name.ends_with(".appimage"),
                PlatformKind::LinuxTarball => name.contains("linux") && name.ends_with(".tar.gz"),
                PlatformKind::MacOs => name.contains("macos") && name.ends_with(".tar.gz"),
            }
        })
        .cloned()
}

fn select_asset(assets: &[ReleaseAsset]) -> Option<ReleaseAsset> {
    select_asset_for(assets, current_platform())
}

fn choose_release(
    releases: Vec<Release>,
    allow_prereleases: bool,
    platform: PlatformKind,
) -> Option<Release> {
    let mut candidates: Vec<Release> = releases
        .into_iter()
        .filter(|r| allow_prereleases || !r.version().contains('-'))
        .filter(|r| select_asset_for(r.assets(), platform).is_some())
        .collect();
    candidates.sort_by(|a, b| {
        self_update::version::cmp_versions(b.version(), a.version())
            .unwrap_or(std::cmp::Ordering::Equal)
    });
    candidates.into_iter().next()
}

fn configure_builder() -> github::UpdateBuilder {
    let mut builder = github::Update::configure();
    builder
        .repo_owner(REPO_OWNER)
        .repo_name(REPO_NAME)
        .bin_name("azoth")
        .current_version(CURRENT_VERSION)
        .update_strategy(UpdateStrategy::Latest)
        .unattended()
        .check_install_path_writable(true)
        .asset_matcher(select_asset);

    #[cfg(target_os = "linux")]
    if let Some(appimage) = running_appimage() {
        builder.bin_install_path(appimage).verify_binary(|path| {
            use std::os::unix::fs::PermissionsExt;
            let mut perms = std::fs::metadata(path)?.permissions();
            perms.set_mode(0o755);
            std::fs::set_permissions(path, perms)?;
            Ok(())
        });
    } else {
        builder.bin_path_in_archive("azoth-{{ version }}-linux-x86_64/azoth");
    }

    #[cfg(target_os = "macos")]
    if running_inside_app_bundle() {
        builder.bundle_path_in_archive("Azoth.app");
    } else {
        builder.bin_path_in_archive("Azoth.app/Contents/MacOS/azoth");
    }

    builder
}

fn friendly_error(err: &Error) -> String {
    match err {
        Error::InstallPathNotWritable { .. } => {
            "Permission denied replacing binary. Download the new installer from GitHub."
                .to_string()
        }
        Error::AppTranslocated { .. } => "Move Azoth to Applications before updating.".to_string(),
        Error::RateLimited { .. } => "GitHub rate limit reached. Try again later.".to_string(),
        other => other.to_string(),
    }
}

/// Starts a background check against GitHub Releases.
pub fn spawn_check() -> Receiver<UpdateEvent> {
    let (tx, rx) = mpsc::channel();
    std::thread::spawn(move || {
        let status = match configure_builder().build() {
            Ok(updater) => match updater.get_newer_releases() {
                Ok(releases) => match choose_release(
                    releases.into_vec(),
                    include_prereleases(),
                    current_platform(),
                ) {
                    Some(release) => {
                        let version = release.version().to_string();
                        log::info(&format!("update available: v{version}"));
                        UpdateStatus::Available { version }
                    }
                    None => {
                        log::info("no updates available");
                        UpdateStatus::UpToDate
                    }
                },
                Err(e) => {
                    log::warn(&format!("update check failed: {e}"));
                    UpdateStatus::Error(format!("Check failed: {}", friendly_error(&e)))
                }
            },
            Err(e) => {
                log::warn(&format!("updater init failed: {e}"));
                UpdateStatus::Error(format!("Updater unavailable: {}", friendly_error(&e)))
            }
        };
        let _ = tx.send(UpdateEvent::Checked(status));
    });
    rx
}

/// Starts a background download and in-place binary replacement for `version`,
/// streaming progress 0..=100.
pub fn spawn_install(version: String) -> Receiver<UpdateEvent> {
    let (tx, rx) = mpsc::channel();
    std::thread::spawn(move || {
        let mut builder = configure_builder();
        builder.release_tag(format!("v{version}"));

        let last_pct = AtomicU8::new(0);
        let prog_tx = tx.clone();
        let prog_ver = version.clone();
        builder.progress_callback(move |downloaded, total| {
            if let Some(total) = total.filter(|&t| t > 0) {
                let pct = ((downloaded.saturating_mul(100)) / total).min(100) as u8;
                let prev = last_pct.swap(pct, Ordering::Relaxed);
                if pct != prev {
                    let _ = prog_tx.send(UpdateEvent::DownloadProgress {
                        version: prog_ver.clone(),
                        progress: pct,
                    });
                }
            }
        });

        let updater = match builder.build() {
            Ok(u) => u,
            Err(e) => {
                log::warn(&format!("updater init failed: {e}"));
                let _ = tx.send(UpdateEvent::Failed(format!(
                    "Updater unavailable: {}",
                    friendly_error(&e)
                )));
                return;
            }
        };

        match updater.update_extended() {
            Ok(status) => {
                let installed = status.version().unwrap_or(&version).to_string();
                log::info(&format!("installed update v{installed}"));
                let _ = tx.send(UpdateEvent::Installed { version: installed });
            }
            Err(e) => {
                log::warn(&format!("update install failed: {e}"));
                let _ = tx.send(UpdateEvent::Failed(format!(
                    "Update failed: {}",
                    friendly_error(&e)
                )));
            }
        }
    });
    rx
}

/// Relaunches Azoth into the newly installed executable.
pub fn restart() -> Result<(), String> {
    log::info("restarting into updated binary");

    #[cfg(target_os = "linux")]
    if let Some(appimage) = running_appimage() {
        use std::os::unix::process::CommandExt;
        let err = std::process::Command::new(appimage)
            .args(std::env::args_os().skip(1))
            .exec();
        return Err(format!("Failed to restart: {err}"));
    }

    match self_update::restart::restart() {
        Ok(never) => match never {},
        Err(e) => Err(format!("Failed to restart: {e}")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample_assets() -> Vec<ReleaseAsset> {
        vec![
            ReleaseAsset::new("Azoth-0.4.0-beta-windows-x64-setup.exe", "https://example/setup"),
            ReleaseAsset::new("Azoth-0.4.0-beta-windows-x64.exe", "https://example/win"),
            ReleaseAsset::new("Azoth-0.4.0-beta-x86_64.AppImage", "https://example/appimage"),
            ReleaseAsset::new("azoth-0.4.0-beta-linux-x86_64.tar.gz", "https://example/linux"),
            ReleaseAsset::new("Azoth-0.4.0-beta-macos-arm64.dmg", "https://example/dmg"),
            ReleaseAsset::new("Azoth-0.4.0-beta-macos-arm64.tar.gz", "https://example/macos"),
        ]
    }

    #[test]
    fn selects_right_asset_per_platform() {
        let assets = sample_assets();
        assert_eq!(
            select_asset_for(&assets, PlatformKind::Windows)
                .unwrap()
                .name(),
            "Azoth-0.4.0-beta-windows-x64.exe"
        );
        assert_eq!(
            select_asset_for(&assets, PlatformKind::LinuxAppImage)
                .unwrap()
                .name(),
            "Azoth-0.4.0-beta-x86_64.AppImage"
        );
        assert_eq!(
            select_asset_for(&assets, PlatformKind::LinuxTarball)
                .unwrap()
                .name(),
            "azoth-0.4.0-beta-linux-x86_64.tar.gz"
        );
        assert_eq!(
            select_asset_for(&assets, PlatformKind::MacOs)
                .unwrap()
                .name(),
            "Azoth-0.4.0-beta-macos-arm64.tar.gz"
        );
    }

    #[test]
    fn filters_prereleases_and_picks_newest_matching_release() {
        let make = |ver: &str, assets: Vec<ReleaseAsset>| {
            Release::builder()
                .version(ver)
                .assets(assets)
                .build()
                .unwrap()
        };
        let releases = vec![
            make("0.4.0-beta", sample_assets()),
            make("0.3.5", sample_assets()),
            make("0.5.0", vec![]),
        ];

        // Stable channel skips 0.4.0-beta and skips 0.5.0 (missing asset).
        let stable = choose_release(releases.clone(), false, PlatformKind::Windows).unwrap();
        assert_eq!(stable.version(), "0.3.5");

        // Pre-release channel picks newest matching release (0.4.0-beta > 0.3.5).
        let beta = choose_release(releases, true, PlatformKind::Windows).unwrap();
        assert_eq!(beta.version(), "0.4.0-beta");
    }
}
