//! 0.1.15까지의 이름(HossamAppManager)으로 된 exe, 데이터 폴더, 자동 시작, MCP 등록을 지금 이름으로 이어 쓴다.
//!
//! 하지 못한 일은 옛 이름을 그대로 쓰고 다음에 켤 때 다시 한다.
//! 1. 옛 이름의 exe를 켜면 옆에 지금 이름으로 복사해 켜고 물러난다(`hand_over`).
//! 2. 켤 때 데이터 폴더의 이름을 바꾼다(`move_data`).
//! 3. 켜진 뒤에 자동 시작과 MCP 등록을 옮긴다(`settle`).
//!
//! 옛 이름의 exe는 숨겨서 남긴다. 사용자가 만든 바로 가기, 예약 작업, 다른 AI 프로그램의 설정, 열려 있는
//! AI 대화가 그 경로를 쓴다. 켜면 1번에 따라 지금 이름의 exe가 켜진다.

use std::{
    fs,
    path::{Path, PathBuf},
};

use anyhow::Result;
use windows::{
    Win32::Storage::FileSystem::{
        FILE_ATTRIBUTE_HIDDEN, FILE_FLAGS_AND_ATTRIBUTES, GetFileAttributesW, SetFileAttributesW,
    },
    core::HSTRING,
};

use crate::{autostart, connect::Places, exe, install::retry, selfupdate, store::Store};

const EXE: &str = "mallang-app-manager.exe";
/// 받은 이름 그대로 쓰는 exe.
const DOWNLOADED: &str = "mallang-app-manager-windows-x64.exe";
const OLD_EXES: [&str; 2] = ["HossamAppManager.exe", "hossam-app-manager-windows-x64.exe"];
/// 지금 이름을 모르는 마지막 버전.
const LAST_OLD: &str = "0.1.15";
const OWN: &str = env!("CARGO_PKG_VERSION");

fn has_old_name(exe: &Path) -> bool {
    let name = exe.file_name().unwrap_or_default();
    OLD_EXES.iter().any(|old| name.eq_ignore_ascii_case(old))
}

/// 같은 exe이거나, 한 폴더에 있는 옛 이름의 exe와 지금 이름의 exe인가.
pub fn same_app(a: &Path, b: &Path) -> bool {
    let folder = |path: &Path| exe::real_path(path.parent()?);
    exe::same_path(a, b)
        || (has_old_name(a) || has_old_name(b))
            && folder(a).is_some_and(|dir| folder(b) == Some(dir))
}

/// 지금 이름을 아는 버전인가. 버전을 읽지 못하면 모르는 것으로 본다.
fn knows_new_name(exe: &Path) -> bool {
    exe::version(exe).is_some_and(|own| exe::newer(&own, LAST_OLD))
}

fn old_exes(base: &Path) -> impl Iterator<Item = PathBuf> {
    let paths = OLD_EXES.map(|name| base.join(name));
    paths.into_iter().filter(|path| path.is_file())
}

/// 지난 업데이트가 남긴 파일을 지운다. 옛 exe와 옛 데이터 폴더만 아는 중계 프로세스가 남아 있으면 `false`.
pub fn clean(store: &Store, exe: &Path) -> bool {
    let [a, b] = OLD_EXES.map(|name| store.base().join(name));
    selfupdate::clean(store, &[exe.into(), a, b])
}

/// 지금 이름의 exe에 넘겨야 하면 그 경로. `clean`은 `clean`의 결과다.
pub fn successor(store: &Store, exe: &Path, clean: bool) -> Option<PathBuf> {
    if !has_old_name(exe) {
        return None;
    }
    // 목록이 없으면 처음 켠 것이라 묻는 창이 뜰 수 있다. 읽지 못하면 이 exe가 알린다.
    if !matches!(store.load_config(), Ok(Some(_))) {
        return None;
    }
    let paths = [EXE, DOWNLOADED].map(|name| store.base().join(name));
    let found = paths.iter().find(|path| path.is_file()).cloned();
    found.or_else(|| clean.then(|| store.base().join(EXE)))
}

/// 지금 이름의 exe를 켜고 화면이 준비될 때까지 기다린다. 실행 중 표시를 놓은 뒤에 부른다.
/// 켜지지 않으면 새로 넣은 exe를 지운다. 이 exe로 계속 쓰면 된다.
pub fn hand_over(exe: &Path, new: &Path, args: &[String]) -> Result<()> {
    // 이미 있는 것이 이 exe보다 옛것이면 바꾼다.
    let place = !new.is_file() || exe::version(new).is_some_and(|it| exe::newer(OWN, &it));
    if place {
        put(exe, new)?;
    }
    let result = selfupdate::start(new, args);
    if result.is_err() && place {
        let _ = retry(|| fs::remove_file(new));
    }
    result
}

/// 다 복사한 뒤에 이름을 바꾼다. 도중에 꺼져도 깨진 exe가 남지 않는다.
fn put(from: &Path, to: &Path) -> Result<()> {
    let temp = to.with_extension("tmp");
    fs::copy(from, &temp)?;
    // 숨긴 옛 exe에서 복사하면 숨김까지 따라온다.
    set_hidden(&temp, false);
    retry(|| fs::rename(&temp, to)).inspect_err(|_| {
        let _ = fs::remove_file(&temp);
    })?;
    Ok(())
}

/// 데이터 폴더를 지금 이름으로 바꾼다. 데이터를 읽기 전에 부른다.
/// 옛 데이터 폴더만 아는 exe가 남아 있으면 그것이 빈 목록으로 켜지지 않게 그대로 둔다.
pub fn move_data(store: &Store) {
    if store.uses_old_dir() && old_exes(store.base()).all(|old| knows_new_name(&old)) {
        let _ = store.rename_data();
    }
}

/// 지금 이름의 exe가 제대로 켜진 뒤에 등록을 옮긴다. AI 프로그램을 부르느라 오래 걸릴 수 있다.
pub fn settle(exe: &Path) {
    if has_old_name(exe) {
        return;
    }
    let _ = autostart::adopt(exe);
    Places::system().adopt(exe);
    for old in old_exes(exe.parent().unwrap_or(exe)) {
        // 지금 이름을 모르는 exe는 옛 폴더에 목록을 새로 만든다. 켜져 있으면 다음에 바꾼다.
        if knows_new_name(&old) || put(exe, &old).is_ok() {
            set_hidden(&old, true);
        }
    }
}

fn set_hidden(path: &Path, on: bool) {
    let path = HSTRING::from(path);
    // SAFETY: 글은 호출이 끝날 때까지 살아 있다. 실패해도 쓰는 데는 지장이 없다.
    unsafe {
        let now = GetFileAttributesW(&path);
        if now != u32::MAX {
            let rest = now & !FILE_ATTRIBUTE_HIDDEN.0;
            let hidden = if on { FILE_ATTRIBUTE_HIDDEN.0 } else { 0 };
            let _ = SetFileAttributesW(&path, FILE_FLAGS_AND_ATTRIBUTES(rest | hidden));
        }
    }
}

#[cfg(test)]
mod tests {
    use std::os::windows::fs::OpenOptionsExt;

    use super::*;
    use crate::{model::Config, store};

    #[test]
    fn 한_폴더의_옛_이름만_같은_앱으로_본다() {
        let dir = tempfile::tempdir().unwrap();
        let at = |name: &str| dir.path().join(name);
        assert!(same_app(&at(OLD_EXES[0]), &at(EXE)));
        assert!(same_app(&at(EXE), &at(OLD_EXES[1])));
        assert!(!same_app(&at("a.exe"), &at(EXE)));
        assert!(!same_app(&at("sub").join(OLD_EXES[0]), &at(EXE)));
    }

    #[test]
    fn 옛_자료를_쓰는_것이_남아_있으면_옮기지_않는다() {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::new(dir.path());
        let (old, new) = (dir.path().join(OLD_EXES[0]), dir.path().join(EXE));
        let data = dir.path().join(store::OLD_DATA_DIR);
        fs::create_dir(&data).unwrap();
        assert_eq!(successor(&store, &old, true), None, "목록이 없다");
        store.save_config(&Config::default()).unwrap();
        assert_eq!(store.data_dir(), data);
        assert_eq!(successor(&store, &old, true), Some(new.clone()));
        assert_eq!(successor(&store, &new, true), None);

        // 버전을 알 수 없는 옛 exe.
        fs::write(&old, "").unwrap();
        move_data(&store);
        assert_eq!(store.data_dir(), data);
        fs::remove_file(&old).unwrap();

        // 업데이트하기 전의 exe를 AI 대화가 쓰고 있다.
        let left = dir.path().join("HossamAppManager.exe.old");
        fs::write(&left, "").unwrap();
        let held = fs::OpenOptions::new()
            .read(true)
            .share_mode(0)
            .open(&left)
            .unwrap();
        assert!(!clean(&store, &new));
        assert_eq!(successor(&store, &old, false), None);
        drop(held);
        assert!(clean(&store, &new) && !left.exists());

        move_data(&store);
        assert_eq!(store.data_dir(), dir.path().join(store::DATA_DIR));
        assert!(!data.exists() && store.load_config().unwrap().is_some());
    }
}
