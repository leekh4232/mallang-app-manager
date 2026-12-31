//! Windows에 로그인할 때 자동으로 켜기. 현재 사용자의 레지스트리에만 등록한다.

use std::path::Path;

use anyhow::{Context, Result};
use windows::{
    Win32::{
        Foundation::ERROR_FILE_NOT_FOUND,
        System::Registry::{
            HKEY_CURRENT_USER, REG_BINARY, REG_ROUTINE_FLAGS, REG_SZ, REG_VALUE_TYPE,
            RRF_RT_REG_BINARY, RRF_RT_REG_SZ, RegDeleteKeyValueW, RegGetValueW, RegSetKeyValueW,
        },
    },
    core::{PCWSTR, w},
};

use crate::legacy;

const FAILED: &str = "Windows 시작 프로그램 설정을 바꾸지 못했습니다";

const KEY: PCWSTR = w!(r"Software\Microsoft\Windows\CurrentVersion\Run");
/// 작업 관리자의 「시작 앱」에서 끈 것을 적어 두는 곳.
const APPROVED: PCWSTR =
    w!(r"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run");
const NAME: PCWSTR = w!("mallang-app-manager");
/// 0.1.15까지 쓰던 이름.
const OLD_NAME: PCWSTR = w!("HossamAppManager");

#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Registered {
    No,
    Yes,
    /// 다른 폴더에 있는 이 프로그램이 등록되어 있다.
    Elsewhere,
}

fn command(exe: &Path) -> String {
    format!("\"{}\" --tray", exe.display())
}

/// 값이 없으면 `None`.
fn read(key: PCWSTR, name: PCWSTR, kind: REG_ROUTINE_FLAGS) -> Option<Vec<u8>> {
    let mut data = vec![0u8; 2048];
    let mut size = data.len() as u32;
    // SAFETY: 버퍼의 크기를 바이트로 넘긴다.
    let result = unsafe {
        RegGetValueW(
            HKEY_CURRENT_USER,
            key,
            name,
            kind,
            None,
            Some(data.as_mut_ptr().cast()),
            Some(&mut size),
        )
    };
    if result == ERROR_FILE_NOT_FOUND {
        return None;
    }
    // 읽지 못한 값은 비어 있는 것으로 본다.
    data.truncate(if result.is_ok() { size as usize } else { 0 });
    Some(data)
}

fn write(key: PCWSTR, name: PCWSTR, kind: REG_VALUE_TYPE, data: &[u8]) -> Result<()> {
    let (start, size) = (data.as_ptr().cast(), data.len() as u32);
    // SAFETY: 버퍼의 크기를 바이트로 넘긴다.
    unsafe { RegSetKeyValueW(HKEY_CURRENT_USER, key, name, kind.0, Some(start), size) }
        .ok()
        .context(FAILED)
}

fn delete(key: PCWSTR, name: PCWSTR) -> Result<()> {
    // SAFETY: 이름은 정적 문자열이다.
    match unsafe { RegDeleteKeyValueW(HKEY_CURRENT_USER, key, name) } {
        ERROR_FILE_NOT_FOUND => Ok(()),
        result => result.ok().context(FAILED),
    }
}

/// 등록된 명령.
fn text(name: PCWSTR) -> Option<String> {
    let data = read(KEY, name, RRF_RT_REG_SZ)?;
    let units = data
        .as_chunks::<2>()
        .0
        .iter()
        .map(|x| u16::from_le_bytes(*x));
    let units: Vec<u16> = units.take_while(|unit| *unit != 0).collect();
    Some(String::from_utf16_lossy(&units))
}

pub fn registered(exe: &Path) -> Registered {
    match text(NAME).or_else(|| text(OLD_NAME)) {
        None => Registered::No,
        Some(now) if now.to_lowercase() == command(exe).to_lowercase() => Registered::Yes,
        Some(_) => Registered::Elsewhere,
    }
}

pub fn set(exe: &Path, on: bool) -> Result<()> {
    if on {
        let units = command(exe).encode_utf16().chain([0]).collect::<Vec<_>>();
        let data: Vec<u8> = units.into_iter().flat_map(u16::to_le_bytes).collect();
        write(KEY, NAME, REG_SZ, &data)?;
    } else {
        delete(KEY, NAME)?;
    }
    delete(KEY, OLD_NAME)
}

/// 옛 이름이나 옛 exe로 등록한 것을 지금 이름의 `exe`로 옮긴다. 다른 폴더의 것은 그대로 둔다.
pub fn adopt(exe: &Path) -> Result<()> {
    let old = text(OLD_NAME);
    let Some(now) = old.clone().or_else(|| text(NAME)) else {
        return Ok(());
    };
    let path = now.trim_start_matches('"').split('"').next();
    let ours = path.is_some_and(|path| legacy::same_app(Path::new(path), exe));
    if !ours || registered(exe) == Registered::Yes && old.is_none() {
        return Ok(());
    }
    // 작업 관리자에서 꺼 두었으면 옮긴 뒤에도 꺼져 있어야 한다.
    if old.is_some()
        && let Some(data) = read(APPROVED, OLD_NAME, RRF_RT_REG_BINARY)
    {
        write(APPROVED, NAME, REG_BINARY, &data)?;
    }
    set(exe, true)?;
    delete(APPROVED, OLD_NAME)
}
