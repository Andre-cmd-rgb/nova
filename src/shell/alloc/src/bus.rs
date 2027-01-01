//! Pictures in D-Bus messages that are not what they say.
//!
//! A tray icon's pixmaps and a notification's picture are raw pixels with a
//! size beside them, and Quickshell reads as many as the size says: one of
//! 4000x4000 in 16 bytes, which any app can send, crashes the shell, and a
//! hint of another type aborts it. So Qt is handed a copy of such a message
//! without the picture, or with its pixels laid out as Quickshell reads them.
//! Every other message reaches it untouched.
//!
//! Qt's D-Bus module gets each message from libdbus by a filter on its
//! connection or as the reply to a call: both are this library's, which go on
//! to libdbus's own.

use std::ffi::{c_char, c_int, c_uint, c_void, CStr};
use std::mem::transmute;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Mutex, OnceLock};

type Ptr = *mut c_void;
type Filter = unsafe extern "C" fn(Ptr, Ptr, Ptr) -> c_int;
type Free = Option<unsafe extern "C" fn(Ptr)>;

/// A place in a message: libdbus's DBusMessageIter, which is 72 bytes.
#[repr(C)]
struct At([usize; 16]);

const NOWHERE: At = At([0; 16]);

/// libdbus, which Quickshell has loaded: the library links to none itself.
macro_rules! libdbus {
    ($($name:ident = $symbol:literal: fn($($arg:ty),*) $(-> $ret:ty)?;)*) => {
        struct Dbus { $($name: unsafe extern "C" fn($($arg),*) $(-> $ret)?,)* }
        impl Dbus {
            fn find() -> Option<Dbus> {
                // SAFETY: each symbol has the type libdbus's own header gives it.
                Some(Dbus { $($name: unsafe {
                    transmute::<Ptr, Option<unsafe extern "C" fn($($arg),*) $(-> $ret)?>>(crate::next($symbol))?
                },)* })
            }
        }
    };
}

libdbus! {
    message = c"dbus_message_new": fn(c_int) -> Ptr;
    unref = c"dbus_message_unref": fn(Ptr);
    kind = c"dbus_message_get_type": fn(Ptr) -> c_int;
    path = c"dbus_message_get_path": fn(Ptr) -> *const c_char;
    set_path = c"dbus_message_set_path": fn(Ptr, *const c_char) -> c_uint;
    interface = c"dbus_message_get_interface": fn(Ptr) -> *const c_char;
    set_interface = c"dbus_message_set_interface": fn(Ptr, *const c_char) -> c_uint;
    member = c"dbus_message_get_member": fn(Ptr) -> *const c_char;
    set_member = c"dbus_message_set_member": fn(Ptr, *const c_char) -> c_uint;
    error = c"dbus_message_get_error_name": fn(Ptr) -> *const c_char;
    set_error = c"dbus_message_set_error_name": fn(Ptr, *const c_char) -> c_uint;
    sender = c"dbus_message_get_sender": fn(Ptr) -> *const c_char;
    set_sender = c"dbus_message_set_sender": fn(Ptr, *const c_char) -> c_uint;
    destination = c"dbus_message_get_destination": fn(Ptr) -> *const c_char;
    set_destination = c"dbus_message_set_destination": fn(Ptr, *const c_char) -> c_uint;
    serial = c"dbus_message_get_serial": fn(Ptr) -> c_uint;
    set_serial = c"dbus_message_set_serial": fn(Ptr, c_uint);
    reply_serial = c"dbus_message_get_reply_serial": fn(Ptr) -> c_uint;
    set_reply_serial = c"dbus_message_set_reply_serial": fn(Ptr, c_uint) -> c_uint;
    no_reply = c"dbus_message_get_no_reply": fn(Ptr) -> c_uint;
    set_no_reply = c"dbus_message_set_no_reply": fn(Ptr, c_uint);
    start = c"dbus_message_iter_init": fn(Ptr, *mut At) -> c_uint;
    start_append = c"dbus_message_iter_init_append": fn(Ptr, *mut At);
    advance = c"dbus_message_iter_next": fn(*mut At) -> c_uint;
    enter = c"dbus_message_iter_recurse": fn(*mut At, *mut At);
    type_at = c"dbus_message_iter_get_arg_type": fn(*mut At) -> c_int;
    element_type = c"dbus_message_iter_get_element_type": fn(*mut At) -> c_int;
    signature = c"dbus_message_iter_get_signature": fn(*mut At) -> *mut c_char;
    free = c"dbus_free": fn(Ptr);
    get = c"dbus_message_iter_get_basic": fn(*mut At, Ptr);
    get_array = c"dbus_message_iter_get_fixed_array": fn(*mut At, Ptr, *mut c_int);
    put = c"dbus_message_iter_append_basic": fn(*mut At, c_int, *const c_void) -> c_uint;
    put_array = c"dbus_message_iter_append_fixed_array": fn(*mut At, c_int, *const c_void, c_int) -> c_uint;
    open = c"dbus_message_iter_open_container": fn(*mut At, c_int, *const c_char, *mut At) -> c_uint;
    close = c"dbus_message_iter_close_container": fn(*mut At, *mut At) -> c_uint;
    add_filter = c"dbus_connection_add_filter": fn(Ptr, Filter, Ptr, Free) -> c_uint;
    remove_filter = c"dbus_connection_remove_filter": fn(Ptr, Filter, Ptr);
    steal_reply = c"dbus_pending_call_steal_reply": fn(Ptr) -> Ptr;
}

fn dbus() -> Option<&'static Dbus> {
    static DBUS: OnceLock<Option<Dbus>> = OnceLock::new();
    DBUS.get_or_init(Dbus::find).as_ref()
}

// ------------------------------------------------------------- the pictures

/// A tray icon's side at most, and a notification's: more is drawn nowhere.
const LARGEST: i64 = 1024;

/// A notification's picture, as its hint says it is.
#[derive(Clone, Copy, Debug)]
struct Picture<'a> {
    width: i64,
    height: i64,
    stride: i64,
    alpha: bool,
    bits: i64,
    channels: i64,
    bytes: &'a [u8],
}

#[derive(Debug, PartialEq)]
enum Verdict {
    Good,
    Bad,
    /// Good once laid out anew: width, height, bytes a row, and the bytes.
    Anew(i32, i32, i32, Vec<u8>),
}

impl Picture<'_> {
    /// Quickshell reads rows at QImage's own length, a multiple of 4 bytes,
    /// whatever the sender says, and keeps every pixel: rows of another
    /// length, a last row cut short and a picture larger than it is shown
    /// are laid out anew, every nth pixel of the last.
    fn verdict(&self) -> Verdict {
        let Picture {
            width,
            height,
            stride,
            channels,
            ..
        } = *self;
        let sane = self.bits == 8
            && channels == if self.alpha { 4 } else { 3 }
            && (1..=32767).contains(&width)
            && (1..=32767).contains(&height)
            && stride >= width * channels
            && self.bytes.len() as i64 >= stride * (height - 1) + width * channels;
        if !sane {
            return Verdict::Bad;
        }
        let row = |width: i64| (width * channels + 3) & !3;
        if stride == row(width)
            && self.bytes.len() as i64 >= stride * height
            && width.max(height) <= LARGEST
        {
            return Verdict::Good;
        }
        let step = (width.max(height) + LARGEST - 1) / LARGEST;
        let (wide, high) = ((width / step).max(1), (height / step).max(1));
        let mut bytes = Vec::with_capacity((row(wide) * high) as usize);
        for y in 0..high {
            for x in 0..wide {
                let at = (y * step * stride + x * step * channels) as usize;
                bytes.extend_from_slice(&self.bytes[at..at + channels as usize]);
            }
            bytes.resize((row(wide) * (y + 1)) as usize, 0);
        }
        Verdict::Anew(wide as i32, high as i32, row(wide) as i32, bytes)
    }
}

/// Whether a tray icon's pixmap holds the pixels it says, and not too many.
fn tray_fits(width: i64, height: i64, bytes: usize) -> bool {
    (1..=LARGEST).contains(&width)
        && (1..=LARGEST).contains(&height)
        && bytes as i64 >= width * height * 4
}

/// Whether a menu entry's icon is a PNG of a size an icon has: a few hundred
/// KB of one can be 8192x8192 pixels, 256 MB once read.
fn png_fits(bytes: &[u8]) -> bool {
    let side = |at: usize| {
        bytes
            .get(at..at + 4)
            .map(|b| u32::from_be_bytes([b[0], b[1], b[2], b[3]]))
    };
    bytes.starts_with(b"\x89PNG\r\n\x1a\n")
        && [side(16), side(20)]
            .iter()
            .all(|side| side.is_some_and(|side| i64::from(side) <= LARGEST))
}

// ------------------------------------------------------------- the messages

impl Dbus {
    /// The type of what <at> is at, as in "a{sv}".
    unsafe fn signature_at(&self, at: &mut At) -> Vec<u8> {
        let text = (self.signature)(at);
        if text.is_null() {
            return Vec::new();
        }
        let copy = CStr::from_ptr(text).to_bytes().to_vec();
        (self.free)(text.cast());
        copy
    }

    unsafe fn inside(&self, at: &mut At) -> At {
        let mut inner = NOWHERE;
        (self.enter)(at, &mut inner);
        inner
    }

    /// The array of bytes <at> is at.
    unsafe fn bytes(&self, at: &mut At) -> &'static [u8] {
        let (mut first, mut count) = (std::ptr::null::<u8>(), 0);
        (self.get_array)(&mut self.inside(at), (&raw mut first).cast(), &mut count);
        if first.is_null() || count <= 0 {
            return &[];
        }
        std::slice::from_raw_parts(first, count as usize)
    }

    /// A struct of numbers that ends in an array of bytes.
    unsafe fn pixels(&self, at: &mut At) -> ([i64; 6], &'static [u8]) {
        let mut numbers = [0; 6];
        let mut inner = self.inside(at);
        for number in &mut numbers {
            if (self.type_at)(&mut inner) == c_int::from(b'a') {
                break;
            }
            let mut value = 0i32;
            (self.get)(&mut inner, (&raw mut value).cast());
            *number = i64::from(value);
            (self.advance)(&mut inner);
        }
        (numbers, self.bytes(&mut inner))
    }

    unsafe fn text(&self, at: &mut At) -> &'static [u8] {
        let mut text = std::ptr::null::<c_char>();
        (self.get)(at, (&raw mut text).cast());
        CStr::from_ptr(text).to_bytes()
    }

    /// What to do with what <at> is at, whatever message it is in.
    unsafe fn judge(&self, at: &mut At) -> Verdict {
        let good = |good| if good { Verdict::Good } else { Verdict::Bad };
        match (self.type_at)(at) as u8 {
            b'r' if self.signature_at(at) == b"(iiay)" => {
                let ([width, height, ..], bytes) = self.pixels(at);
                good(tray_fits(width, height, bytes.len()))
            }
            b'e' => {
                let mut entry = self.inside(at);
                if (self.type_at)(&mut entry) != c_int::from(b's') {
                    return Verdict::Good;
                }
                let name = self.text(&mut entry);
                if !matches!(
                    name,
                    b"image-data" | b"image_data" | b"icon_data" | b"icon-data"
                ) || (self.advance)(&mut entry) == 0
                    || (self.type_at)(&mut entry) != c_int::from(b'v')
                {
                    return Verdict::Good;
                }
                let mut value = self.inside(&mut entry);
                let signature = self.signature_at(&mut value);
                if name == b"icon-data" {
                    return good(signature == b"ay" && png_fits(self.bytes(&mut value)));
                }
                if signature != b"(iiibiiay)" {
                    return Verdict::Bad;
                }
                let ([width, height, stride, alpha, bits, channels], bytes) =
                    self.pixels(&mut value);
                Picture {
                    width,
                    height,
                    stride,
                    alpha: alpha != 0,
                    bits,
                    channels,
                    bytes,
                }
                .verdict()
            }
            _ => Verdict::Good,
        }
    }

    /// Whether everything from <at> on, and in it, is good.
    unsafe fn all_good(&self, at: &mut At) -> bool {
        loop {
            let kind = (self.type_at)(at) as u8;
            if kind == 0 {
                return true;
            }
            let numbers = kind == b'a' && fixed((self.element_type)(at));
            if matches!(kind, b'a' | b'r' | b'e' | b'v')
                && !numbers
                && (self.judge(at) != Verdict::Good || !self.all_good(&mut self.inside(at)))
            {
                return false;
            }
            (self.advance)(at);
        }
    }

    /// Copies everything from <from> on to <to>, but what is bad.
    unsafe fn copy(&self, from: &mut At, to: &mut At) {
        loop {
            let kind = (self.type_at)(from);
            match (kind as u8, self.judge(from)) {
                (0, _) => return,
                (_, Verdict::Bad) => {}
                (_, Verdict::Anew(width, height, row, bytes)) => {
                    self.copy_anew(from, to, [width, height, row], &bytes)
                }
                (b'a' | b'r' | b'e' | b'v', _) => {
                    let mut inner = self.inside(from);
                    // An array and a variant say what they hold.
                    let mut holds = match kind as u8 {
                        b'a' => self.signature_at(from).split_off(1),
                        b'v' => self.signature_at(&mut inner),
                        _ => Vec::new(),
                    };
                    holds.push(0);
                    let named = if holds.len() > 1 {
                        holds.as_ptr().cast()
                    } else {
                        std::ptr::null()
                    };
                    let mut out = NOWHERE;
                    (self.open)(to, kind, named, &mut out);
                    let element = if kind as u8 == b'a' {
                        (self.element_type)(from)
                    } else {
                        0
                    };
                    if fixed(element) {
                        let (mut first, mut count) = (std::ptr::null::<u8>(), 0);
                        (self.get_array)(&mut inner, (&raw mut first).cast(), &mut count);
                        if count > 0 {
                            (self.put_array)(&mut out, element, (&raw const first).cast(), count);
                        }
                    } else {
                        self.copy(&mut inner, &mut out);
                    }
                    (self.close)(to, &mut out);
                }
                _ => {
                    let mut value = 0u64;
                    (self.get)(from, (&raw mut value).cast());
                    (self.put)(to, kind, (&raw const value).cast());
                    if kind as u8 == b'h' {
                        // Reading a descriptor is given one of one's own.
                        crate::files::close(value as c_int);
                    }
                }
            }
            (self.advance)(from);
        }
    }

    /// Copies a hint's entry, its picture laid out anew.
    unsafe fn copy_anew(&self, from: &mut At, to: &mut At, sizes: [i32; 3], bytes: &[u8]) {
        let (mut entry, mut variant, mut picture, mut array) = (NOWHERE, NOWHERE, NOWHERE, NOWHERE);
        let (mut name_at, mut name) = (self.inside(from), std::ptr::null::<c_char>());
        (self.get)(&mut name_at, (&raw mut name).cast());
        (self.advance)(&mut name_at);
        let ([.., alpha, bits, channels], _) = self.pixels(&mut self.inside(&mut name_at));
        (self.open)(to, c_int::from(b'e'), std::ptr::null(), &mut entry);
        (self.put)(&mut entry, c_int::from(b's'), (&raw const name).cast());
        (self.open)(
            &mut entry,
            c_int::from(b'v'),
            c"(iiibiiay)".as_ptr(),
            &mut variant,
        );
        (self.open)(
            &mut variant,
            c_int::from(b'r'),
            std::ptr::null(),
            &mut picture,
        );
        for (kind, number) in [
            (b'i', sizes[0]),
            (b'i', sizes[1]),
            (b'i', sizes[2]),
            (b'b', alpha as i32),
            (b'i', bits as i32),
            (b'i', channels as i32),
        ] {
            (self.put)(&mut picture, c_int::from(kind), (&raw const number).cast());
        }
        (self.open)(&mut picture, c_int::from(b'a'), c"y".as_ptr(), &mut array);
        let first = bytes.as_ptr();
        (self.put_array)(
            &mut array,
            c_int::from(b'y'),
            (&raw const first).cast(),
            bytes.len() as c_int,
        );
        (self.close)(&mut picture, &mut array);
        (self.close)(&mut variant, &mut picture);
        (self.close)(&mut entry, &mut variant);
        (self.close)(to, &mut entry);
    }

    /// <message> without its bad pictures, or None for one that has none.
    unsafe fn cleaned(&self, message: Ptr) -> Option<Ptr> {
        let mut at = NOWHERE;
        if message.is_null() || (self.start)(message, &mut at) == 0 || self.all_good(&mut at) {
            return None;
        }
        static SAID: AtomicBool = AtomicBool::new(false);
        if !SAID.swap(true, Ordering::Relaxed) {
            eprintln!("nova-shell: an app sent a picture that is not what it says; it is left out, or laid out anew");
        }
        let clean = (self.message)((self.kind)(message));
        for (get, set) in [
            (self.path, self.set_path),
            (self.interface, self.set_interface),
            (self.member, self.set_member),
            (self.error, self.set_error),
            (self.sender, self.set_sender),
            (self.destination, self.set_destination),
        ] {
            let value = get(message);
            if !value.is_null() {
                set(clean, value);
            }
        }
        (self.set_serial)(clean, (self.serial)(message));
        if (self.reply_serial)(message) != 0 {
            (self.set_reply_serial)(clean, (self.reply_serial)(message));
        }
        (self.set_no_reply)(clean, (self.no_reply)(message));
        let (mut from, mut to) = (NOWHERE, NOWHERE);
        (self.start)(message, &mut from);
        (self.start_append)(clean, &mut to);
        self.copy(&mut from, &mut to);
        Some(clean)
    }
}

/// Whether an array of <element> is numbers alone, copied whole.
fn fixed(element: c_int) -> bool {
    b"ybnqiuxtd".contains(&(element as u8))
}

// ------------------------------------------------------- in libdbus's place

/// A filter this library stands before.
struct Guarded {
    connection: usize,
    run: Filter,
    data: Ptr,
    free: Free,
}

/// Each, by its address, to find it again as it is removed.
static FILTERS: Mutex<Vec<usize>> = Mutex::new(Vec::new());

unsafe extern "C" fn guard(connection: Ptr, message: Ptr, data: Ptr) -> c_int {
    let real = &*data.cast::<Guarded>();
    let Some((dbus, clean)) = dbus().and_then(|dbus| Some((dbus, dbus.cleaned(message)?))) else {
        return (real.run)(connection, message, real.data);
    };
    let answer = (real.run)(connection, clean, real.data);
    (dbus.unref)(clean);
    answer
}

unsafe extern "C" fn forget(data: Ptr) {
    if let Ok(mut filters) = FILTERS.lock() {
        filters.retain(|filter| *filter != data as usize);
    }
    let real = Box::from_raw(data.cast::<Guarded>());
    if let Some(free) = real.free {
        free(real.data);
    }
}

/// libdbus's, with guard() before the filter.
///
/// # Safety
///
/// As libdbus's.
#[no_mangle]
pub unsafe extern "C" fn dbus_connection_add_filter(
    connection: Ptr,
    run: Filter,
    data: Ptr,
    free: Free,
) -> c_uint {
    let Some(dbus) = dbus() else { return 0 };
    let guarded = Box::into_raw(Box::new(Guarded {
        connection: connection as usize,
        run,
        data,
        free,
    }));
    if let Ok(mut filters) = FILTERS.lock() {
        filters.push(guarded as usize);
    }
    (dbus.add_filter)(connection, guard, guarded.cast(), Some(forget))
}

/// libdbus's, for a filter added as above.
///
/// # Safety
///
/// As libdbus's.
#[no_mangle]
pub unsafe extern "C" fn dbus_connection_remove_filter(connection: Ptr, run: Filter, data: Ptr) {
    let Some(dbus) = dbus() else { return };
    let found = FILTERS.lock().ok().and_then(|filters| {
        filters.iter().rev().copied().find(|filter| {
            let filter = &*(*filter as *const Guarded);
            filter.connection == connection as usize
                && filter.run as usize == run as usize
                && filter.data == data
        })
    });
    if let Some(filter) = found {
        (dbus.remove_filter)(connection, guard, filter as Ptr);
    }
}

/// libdbus's, without the reply's bad pictures.
///
/// # Safety
///
/// As libdbus's.
#[no_mangle]
pub unsafe extern "C" fn dbus_pending_call_steal_reply(call: Ptr) -> Ptr {
    let Some(dbus) = dbus() else {
        return std::ptr::null_mut();
    };
    let reply = (dbus.steal_reply)(call);
    match dbus.cleaned(reply) {
        None => reply,
        Some(clean) => {
            (dbus.unref)(reply);
            clean
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    extern "C" {
        fn dlopen(name: *const c_char, how: c_int) -> Ptr;
        fn dlsym(from: Ptr, name: *const c_char) -> Ptr;
    }

    /// libdbus, loaded for all to see (RTLD_NOW | RTLD_GLOBAL).
    fn loaded() -> &'static Dbus {
        // SAFETY: a library's name; it stays loaded.
        assert!(!unsafe { dlopen(c"libdbus-1.so.3".as_ptr(), 0x102) }.is_null());
        dbus().unwrap()
    }

    /// A message as it would go over the bus.
    fn wire(message: Ptr) -> Vec<u8> {
        type Marshal = unsafe extern "C" fn(Ptr, *mut *mut u8, *mut c_int) -> c_uint;
        let (mut first, mut count) = (std::ptr::null_mut(), 0);
        // SAFETY: libdbus's own, which answers with a block of its own.
        unsafe {
            let marshal: Marshal = transmute(dlsym(
                std::ptr::null_mut(),
                c"dbus_message_marshal".as_ptr(),
            ));
            assert_ne!(marshal(message, &mut first, &mut count), 0);
            let bytes = std::slice::from_raw_parts(first, count as usize).to_vec();
            (loaded().free)(first.cast());
            bytes
        }
    }

    /// A value to put in a message.
    enum Value<'a> {
        Text(&'a CStr),
        Number(i32),
        Flag(bool),
        Bytes(&'a [u8]),
        Struct(Vec<Value<'a>>),
        Array(&'a CStr, Vec<Value<'a>>),
        Variant(&'a CStr, Box<Value<'a>>),
        Entry(&'a CStr, &'a CStr, Box<Value<'a>>),
    }
    use Value::*;

    unsafe fn put(dbus: &Dbus, to: &mut At, value: &Value) {
        let inner = |to: &mut At, kind: u8, holds: Option<&CStr>, each: &dyn Fn(&mut At)| {
            let mut out = NOWHERE;
            let holds = holds.map_or(std::ptr::null(), CStr::as_ptr);
            (dbus.open)(to, c_int::from(kind), holds, &mut out);
            each(&mut out);
            (dbus.close)(to, &mut out);
        };
        match value {
            Text(text) => {
                let text = text.as_ptr();
                (dbus.put)(to, c_int::from(b's'), (&raw const text).cast());
            }
            Number(number) => {
                (dbus.put)(to, c_int::from(b'i'), (&raw const *number).cast());
            }
            Flag(flag) => {
                let flag = u32::from(*flag);
                (dbus.put)(to, c_int::from(b'b'), (&raw const flag).cast());
            }
            Bytes(bytes) => inner(to, b'a', Some(c"y"), &|out| {
                let first = bytes.as_ptr();
                (dbus.put_array)(
                    out,
                    c_int::from(b'y'),
                    (&raw const first).cast(),
                    bytes.len() as c_int,
                );
            }),
            Struct(values) => inner(to, b'r', None, &|out| {
                values.iter().for_each(|value| put(dbus, out, value))
            }),
            Array(holds, values) => inner(to, b'a', Some(holds), &|out| {
                values.iter().for_each(|value| put(dbus, out, value))
            }),
            Variant(holds, value) => inner(to, b'v', Some(holds), &|out| put(dbus, out, value)),
            Entry(name, holds, value) => inner(to, b'e', None, &|out| {
                let name = name.as_ptr();
                (dbus.put)(out, c_int::from(b's'), (&raw const name).cast());
                let mut variant = NOWHERE;
                (dbus.open)(out, c_int::from(b'v'), holds.as_ptr(), &mut variant);
                put(dbus, &mut variant, value);
                (dbus.close)(out, &mut variant);
            }),
        }
    }

    fn message(values: &[Value]) -> Ptr {
        let dbus = loaded();
        // SAFETY: libdbus's calls, in the order its header asks for.
        unsafe {
            let message = (dbus.message)(1);
            (dbus.set_path)(message, c"/org/freedesktop/Notifications".as_ptr());
            (dbus.set_interface)(message, c"org.freedesktop.Notifications".as_ptr());
            (dbus.set_member)(message, c"Notify".as_ptr());
            (dbus.set_sender)(message, c":1.7".as_ptr());
            (dbus.set_destination)(message, c":1.2".as_ptr());
            (dbus.set_serial)(message, 41);
            let mut to = NOWHERE;
            (dbus.start_append)(message, &mut to);
            values.iter().for_each(|value| put(dbus, &mut to, value));
            message
        }
    }

    fn cleaned(values: &[Value]) -> Option<Vec<u8>> {
        // SAFETY: a message just made.
        unsafe { loaded().cleaned(message(values)) }.map(wire)
    }

    fn picture(width: i32, height: i32, stride: i32, channels: i32, bytes: &[u8]) -> Value<'_> {
        Struct(vec![
            Number(width),
            Number(height),
            Number(stride),
            Flag(channels == 4),
            Number(8),
            Number(channels),
            Bytes(bytes),
        ])
    }

    fn hints(values: Vec<Value<'_>>) -> Vec<Value<'_>> {
        vec![
            Text(c"Chat"),
            Number(0),
            Array(c"s", vec![Text(c"reply")]),
            Array(c"{sv}", values),
            Array(c"s", vec![]),
            Number(-1),
        ]
    }

    fn hint<'a>(name: &'a CStr, value: Value<'a>) -> Value<'a> {
        Entry(name, c"(iiibiiay)", Box::new(value))
    }

    fn urgency() -> Value<'static> {
        Entry(c"urgency", c"i", Box::new(Number(2)))
    }

    #[test]
    fn a_message_with_nothing_bad_is_left_alone() {
        let pixels = [7; 64];
        assert_eq!(
            cleaned(&hints(vec![
                hint(c"image-data", picture(4, 4, 16, 4, &pixels)),
                urgency()
            ])),
            None
        );
        assert_eq!(
            cleaned(&[Array(
                c"(iiay)",
                vec![Struct(vec![Number(4), Number(4), Bytes(&pixels)])]
            )]),
            None
        );
        assert_eq!(cleaned(&[]), None);
    }

    #[test]
    fn a_picture_that_is_not_what_it_says_goes_and_the_rest_stays() {
        let without = wire(message(&hints(vec![urgency()])));
        for name in [c"image-data", c"image_data", c"icon_data"] {
            for bad in [
                picture(4000, 4000, 16000, 4, &[7; 16]),
                picture(4, 4, 8, 4, &[7; 64]),
                picture(-4, 4, 16, 4, &[7; 64]),
            ] {
                assert_eq!(
                    cleaned(&hints(vec![hint(name, bad), urgency()])).as_ref(),
                    Some(&without)
                );
            }
            let other = Entry(name, c"(i)", Box::new(Struct(vec![Number(4)])));
            assert_eq!(
                cleaned(&hints(vec![urgency(), other])).as_ref(),
                Some(&without)
            );
        }
    }

    #[test]
    fn a_tray_icons_short_pixmap_goes_and_its_good_one_stays() {
        let pixels = [9; 64];
        let good = || Struct(vec![Number(4), Number(4), Bytes(&pixels)]);
        let bad = |width, height| Struct(vec![Number(width), Number(height), Bytes(&pixels)]);
        let answer = |pictures| vec![Variant(c"a(iiay)", Box::new(Array(c"(iiay)", pictures)))];
        assert_eq!(
            cleaned(&answer(vec![
                bad(65535, 65535),
                good(),
                bad(i32::MAX, i32::MAX),
                bad(0, 0)
            ])),
            Some(wire(message(&answer(vec![good()]))))
        );
        assert_eq!(
            cleaned(&answer(vec![bad(5, 4)])),
            Some(wire(message(&answer(vec![]))))
        );
    }

    #[test]
    fn a_picture_with_rows_of_its_own_length_is_laid_out_as_quickshell_reads_it() {
        // Two rows of a pixel each, 3 bytes apart; then padded to 4.
        let sent = hints(vec![hint(
            c"image-data",
            picture(1, 2, 3, 3, &[1, 2, 3, 4, 5, 6]),
        )]);
        let wanted = hints(vec![hint(
            c"image-data",
            picture(1, 2, 4, 3, &[1, 2, 3, 0, 4, 5, 6, 0]),
        )]);
        assert_eq!(cleaned(&sent), Some(wire(message(&wanted))));
        // libnotify leaves the last row's padding out.
        let sent = hints(vec![hint(
            c"image-data",
            picture(1, 2, 4, 3, &[1, 2, 3, 0, 4, 5, 6]),
        )]);
        assert_eq!(cleaned(&sent), Some(wire(message(&wanted))));
    }

    #[test]
    fn a_large_picture_is_kept_smaller() {
        let bytes = vec![5; 4096 * 2048 * 4];
        let large = Picture {
            width: 4096,
            height: 2048,
            stride: 16384,
            alpha: true,
            bits: 8,
            channels: 4,
            bytes: &bytes,
        };
        assert_eq!(
            large.verdict(),
            Verdict::Anew(1024, 512, 4096, vec![5; 1024 * 512 * 4])
        );
    }

    #[test]
    fn a_menus_icon_is_a_png_of_an_icons_size() {
        let png = |side: u32| {
            [
                b"\x89PNG\r\n\x1a\n\0\0\0\x0dIHDR".as_slice(),
                &side.to_be_bytes(),
                &16u32.to_be_bytes(),
            ]
            .concat()
        };
        assert!(png_fits(&png(64)));
        assert!(!png_fits(&png(8192)));
        assert!(!png_fits(b"<svg/>"));
        assert!(!png_fits(&png(64)[..20]));
        let small = png(64);
        let large = png(8192);
        let entry = |bytes| {
            vec![Array(
                c"{sv}",
                vec![Entry(c"icon-data", c"ay", Box::new(Bytes(bytes)))],
            )]
        };
        assert_eq!(cleaned(&entry(&small)), None);
        assert_eq!(
            cleaned(&entry(&large)),
            Some(wire(message(&[Array(c"{sv}", vec![])])))
        );
    }
}
