//! The numbers of the system calls nova-theme makes itself: open(2)'s flags
//! and openat2's number, as x86_64 has them, the one architecture Nova is
//! built for.
//!
//! open(2)'s flags differ between architectures: arm64 has O_DIRECTORY and
//! O_NOFOLLOW where x86_64 has O_DIRECT and O_LARGEFILE, so x86_64's
//! O_NOFOLLOW there would follow the very link it is meant to refuse. On any
//! other architecture nova-theme does not build, rather than pass a flag
//! other than the one it means: a port adds its table here on purpose.

#[cfg(not(target_arch = "x86_64"))]
compile_error!(
    "nova-theme knows open(2)'s flags for x86_64 only: a port adds its \
     architecture's to src/theme/src/sys.rs (from the kernel's asm/fcntl.h)"
);

pub const O_RDONLY: i32 = 0;
pub const O_WRONLY: i32 = 0o1;
pub const O_RDWR: i32 = 0o2;
pub const O_CREAT: i32 = 0o100;
pub const O_EXCL: i32 = 0o200;
pub const O_NOCTTY: i32 = 0o400;
pub const O_NONBLOCK: i32 = 0o4000;
pub const O_DIRECTORY: i32 = 0o200000;
pub const O_NOFOLLOW: i32 = 0o400000;
pub const O_CLOEXEC: i32 = 0o2000000;
pub const O_PATH: i32 = 0o10000000;
/// openat2's number, the same on every architecture since Linux 5.6.
pub const SYS_OPENAT2: i64 = 437;

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs::{self, OpenOptions};
    use std::os::unix::fs::OpenOptionsExt;

    /// Each flag does here what it is named for: a link is refused, and a
    /// file is no folder.
    #[test]
    fn the_flags_are_this_architectures() {
        let dir = std::env::temp_dir().join(format!("nova-theme-sys.{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        fs::write(dir.join("file"), b"x").unwrap();
        std::os::unix::fs::symlink(dir.join("file"), dir.join("link")).unwrap();
        let open = |name: &str, flags: i32| {
            OpenOptions::new()
                .read(true)
                .custom_flags(flags)
                .open(dir.join(name))
        };
        // ELOOP (40) for the link, ENOTDIR (20) for the file.
        assert_eq!(
            open("link", O_NOFOLLOW).unwrap_err().raw_os_error(),
            Some(40)
        );
        assert!(open("file", O_NOFOLLOW).is_ok());
        assert_eq!(
            open("file", O_DIRECTORY).unwrap_err().raw_os_error(),
            Some(20)
        );
        assert!(OpenOptions::new()
            .read(true)
            .custom_flags(O_DIRECTORY)
            .open(&dir)
            .is_ok());
        assert!(open("link", O_PATH | O_NOFOLLOW).is_ok());
        fs::remove_dir_all(&dir).unwrap();
    }
}
