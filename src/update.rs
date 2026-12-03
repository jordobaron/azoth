//! Velopack auto-updater backed by GitHub Releases.
//!
//! `init()` must run at the start of `main()` so Velopack can process install,
//! uninstall, and post-update lifecycle hooks before the window opens.

use std::sync::mpsc::{self, Receiver};

use velopack::sources::GithubSource;
use velopack::{Error, UpdateCheck, UpdateInfo, UpdateManager, VelopackApp, VelopackAsset};

use crate::log;

pub const REPO_URL: &str = "https://github.com/jordobaron/azoth";

/// Runs Velopack startup hooks. Must be called at the very start of `main()`.
pub fn init() {
    VelopackApp::build().run();
}

/// Include pre-release GitHub releases when running a pre-release build
/// (such as `-alpha` or `-beta`).
fn include_prereleases() -> bool {
    env!("CARGO_PKG_VERSION").contains('-')
}

fn manager() -> Result<UpdateManager, Error> {
    let source = GithubSource::new(REPO_URL, None, include_prereleases());
    UpdateManager::new(source, None, None)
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
        info: Box<UpdateInfo>,
    },
    Downloading {
        version: String,
        progress: u8,
    },
    ReadyToRestart {
        version: String,
        asset: Box<VelopackAsset>,
    },
    NotInstalled,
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
    DownloadProgress {
        version: String,
        progress: u8,
    },
    Downloaded {
        version: String,
        asset: Box<VelopackAsset>,
    },
    Failed(String),
}

/// Checks locally (no network) whether a downloaded update is already staged
/// and ready to apply on restart.
pub fn pending_restart() -> Option<(String, VelopackAsset)> {
    let um = manager().ok()?;
    let asset = um.get_update_pending_restart()?;
    Some((asset.Version.clone(), asset))
}

/// Starts a background check against GitHub Releases.
pub fn spawn_check() -> Receiver<UpdateEvent> {
    let (tx, rx) = mpsc::channel();
    std::thread::spawn(move || {
        let status = match manager() {
            Ok(um) => {
                if let Some(asset) = um.get_update_pending_restart() {
                    UpdateStatus::ReadyToRestart {
                        version: asset.Version.clone(),
                        asset: Box::new(asset),
                    }
                } else {
                    match um.check_for_updates() {
                        Ok(UpdateCheck::UpdateAvailable(info)) => {
                            let version = info.TargetFullRelease.Version.clone();
                            log::info(&format!("update available: v{version}"));
                            UpdateStatus::Available { version, info }
                        }
                        Ok(UpdateCheck::NoUpdateAvailable | UpdateCheck::RemoteIsEmpty) => {
                            log::info("no updates available");
                            UpdateStatus::UpToDate
                        }
                        Err(e) => {
                            log::warn(&format!("update check failed: {e}"));
                            UpdateStatus::Error(format!("Check failed: {e}"))
                        }
                    }
                }
            }
            Err(Error::NotInstalled(_)) => UpdateStatus::NotInstalled,
            Err(e) => {
                log::warn(&format!("updater init failed: {e}"));
                UpdateStatus::Error(format!("Updater unavailable: {e}"))
            }
        };
        let _ = tx.send(UpdateEvent::Checked(status));
    });
    rx
}

/// Starts a background download for an available update, reporting progress 0..=100.
pub fn spawn_download(info: UpdateInfo) -> Receiver<UpdateEvent> {
    let (tx, rx) = mpsc::channel();
    std::thread::spawn(move || {
        let version = info.TargetFullRelease.Version.clone();
        let um = match manager() {
            Ok(um) => um,
            Err(Error::NotInstalled(_)) => {
                let _ = tx.send(UpdateEvent::Checked(UpdateStatus::NotInstalled));
                return;
            }
            Err(e) => {
                log::warn(&format!("updater init failed: {e}"));
                let _ = tx.send(UpdateEvent::Failed(format!("Updater unavailable: {e}")));
                return;
            }
        };

        let (prog_tx, prog_rx) = mpsc::channel::<i16>();
        let forward_tx = tx.clone();
        let forward_ver = version.clone();
        let progress_thread = std::thread::spawn(move || {
            let mut last = 0u8;
            while let Ok(pct) = prog_rx.recv() {
                let clamped = pct.clamp(0, 100) as u8;
                if clamped != last {
                    last = clamped;
                    let _ = forward_tx.send(UpdateEvent::DownloadProgress {
                        version: forward_ver.clone(),
                        progress: clamped,
                    });
                }
            }
        });

        let result = um.download_updates(&info, Some(prog_tx));
        let _ = progress_thread.join();

        match result {
            Ok(()) => {
                log::info(&format!("downloaded update v{version}"));
                let _ = tx.send(UpdateEvent::Downloaded {
                    version,
                    asset: Box::new(info.TargetFullRelease),
                });
            }
            Err(e) => {
                log::warn(&format!("update download failed: {e}"));
                let _ = tx.send(UpdateEvent::Failed(format!("Download failed: {e}")));
            }
        }
    });
    rx
}

/// Launches the Velopack updater and restarts the application into `asset`.
pub fn apply_and_restart(asset: &VelopackAsset) -> Result<(), String> {
    let um = manager().map_err(|e| format!("Updater unavailable: {e}"))?;
    log::info(&format!("applying update v{} and restarting", asset.Version));
    um.apply_updates_and_restart(asset)
        .map_err(|e| format!("Failed to apply update: {e}"))
}
