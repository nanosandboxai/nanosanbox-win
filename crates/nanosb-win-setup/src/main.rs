//! `nanosb-win-setup check [--json] [--deps DIR] [--home DIR]`
//!
//! Runs the Windows prerequisite checks. Exit code 0 when nothing failed
//! (warnings allowed), 1 when a check failed, 2 on a usage error. Used by
//! install.ps1; `nanosb doctor` calls the library directly.

use std::path::PathBuf;
use std::process::ExitCode;

use nanosb_win_setup::{run, Options, Status};

fn main() -> ExitCode {
    let mut args = std::env::args().skip(1);
    if args.next().as_deref() != Some("check") {
        return usage();
    }
    let (mut json, mut opts) = (false, Options::default());
    while let Some(a) = args.next() {
        match a.as_str() {
            "--json" => json = true,
            "--deps" => match args.next() {
                Some(d) => opts.deps_dir = Some(PathBuf::from(d)),
                None => return usage(),
            },
            "--home" => match args.next() {
                Some(h) => opts.home = Some(PathBuf::from(h)),
                None => return usage(),
            },
            _ => return usage(),
        }
    }
    let report = run(&opts);
    if json {
        println!(
            "{}",
            serde_json::to_string_pretty(&report).expect("serialize report")
        );
    } else {
        for c in &report.checks {
            let tag = match c.status {
                Status::Pass => "PASS",
                Status::Warn => "WARN",
                Status::Fail => "FAIL",
            };
            println!("[{tag}] {}: {}", c.title, c.detail);
            if let Some(f) = &c.fix {
                println!("       fix: {f}");
            }
        }
    }
    if report.ok() {
        ExitCode::SUCCESS
    } else {
        ExitCode::from(1)
    }
}

fn usage() -> ExitCode {
    eprintln!("usage: nanosb-win-setup check [--json] [--deps DIR] [--home DIR]");
    ExitCode::from(2)
}
