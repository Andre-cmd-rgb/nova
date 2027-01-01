//! What hears: NVIDIA's Parakeet TDT 0.6B v3 (25 European languages, told
//! apart by itself, with marks and capitals), run on the CPU by ONNX Runtime.
//!
//! The library is opened as a dictation begins, not linked, so that this
//! builds and tests without it. Its C interface is one table of functions
//! that only ever grows at its end, so any release will do. What is made
//! here lasts as long as the process, which is one dictation long.

use std::collections::BTreeSet;
use std::ffi::{c_char, c_int, c_void, CStr, CString};
use std::fs;
use std::marker::PhantomData;
use std::path::Path;
use std::ptr::null_mut;
use std::sync::Arc;

use crate::weights::left_out;

/// The samples it takes: 16 kHz, mono.
pub const RATE: usize = 16_000;

const LIBRARY: &CStr = c"/usr/lib/libonnxruntime.so.1";
/// The table's version asked for, old enough for any packaged release.
const API_VERSION: u32 = 11;
/// One step of the encoder's output, in hundredths of a second.
const STEP: i64 = 8;
/// The most pieces Parakeet may write without moving on.
const PIECES_A_STEP: usize = 10;
/// The decoder's memory: two layers of 640.
const MEMORY: [i64; 3] = [2, 1, 640];

/// A piece of a word as Parakeet wrote it, at its times in hundredths of a
/// second from the start of what it was given. One that starts a word
/// starts with "▁".
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Token {
    pub text: String,
    pub start: i64,
    pub end: i64,
}

/// What hears: the engine, or a test's stand-in for it.
pub trait Ear: Send {
    fn hear(&mut self, samples: &[f32]) -> Result<Vec<Token>, String>;
    /// Ends the hearing under way, from any thread.
    fn stopper(&self) -> Arc<dyn Fn() + Send + Sync>;
}

type Handle = *mut c_void;

extern "C" {
    fn dlopen(name: *const c_char, flags: c_int) -> Handle;
    fn dlsym(library: Handle, symbol: *const c_char) -> Handle;
    fn dlerror() -> *const c_char;
}
const RTLD_NOW: c_int = 2;

/// struct OrtApiBase.
#[repr(C)]
struct ApiBase {
    api: unsafe extern "C" fn(u32) -> *const Handle,
}

/// struct OrtApi: functions by their place in it.
#[derive(Clone, Copy)]
struct Ort(*const Handle);

// SAFETY: a table that never changes, of functions any thread may call.
unsafe impl Send for Ort {}
unsafe impl Sync for Ort {}

/// The function of OrtApi at a place, as the signature given.
macro_rules! function {
    ($ort:expr, $place:literal, fn($($kind:ty),*) $(-> $result:ty)?) => {
        std::mem::transmute::<Handle, unsafe extern "C" fn($($kind),*) $(-> $result)?>(*$ort.0.add($place))
    };
}

/// Calls one that answers with a status.
macro_rules! call {
    ($ort:expr, $place:literal, $($value:expr => $kind:ty),*) => {
        $ort.check(function!($ort, $place, fn($($kind),*) -> Handle)($($value),*))
    };
}

impl Ort {
    fn open() -> Result<Ort, String> {
        // SAFETY: NUL-terminated names, and the signatures of onnxruntime_c_api.h.
        unsafe {
            let library = dlopen(LIBRARY.as_ptr(), RTLD_NOW);
            if library.is_null() {
                let why = CStr::from_ptr(dlerror()).to_string_lossy();
                return Err(format!("no speech engine: {why}"));
            }
            let base = dlsym(library, c"OrtGetApiBase".as_ptr());
            if base.is_null() {
                return Err("the speech engine is not ONNX Runtime".into());
            }
            let base =
                std::mem::transmute::<Handle, unsafe extern "C" fn() -> *const ApiBase>(base);
            let table = ((*base()).api)(API_VERSION);
            if table.is_null() {
                return Err("the speech engine is too old".into());
            }
            Ok(Ort(table))
        }
    }

    /// A status: null is well, anything else holds why not.
    fn check(self, status: Handle) -> Result<(), String> {
        if status.is_null() {
            return Ok(());
        }
        // SAFETY: GetErrorMessage and ReleaseStatus, on a status that is ours.
        unsafe {
            let words = function!(self, 2, fn(Handle) -> *const c_char)(status);
            let words = CStr::from_ptr(words).to_string_lossy().into_owned();
            function!(self, 93, fn(Handle))(status);
            Err(words)
        }
    }
}

/// What a tensor can hold, by ONNX's number for it.
trait Element: Copy {
    const KIND: c_int;
}
impl Element for f32 {
    const KIND: c_int = 1;
}
impl Element for i32 {
    const KIND: c_int = 6;
}
impl Element for i64 {
    const KIND: c_int = 7;
}

/// A tensor: over numbers of ours, or one the engine made.
struct Tensor<'a> {
    ort: Ort,
    value: Handle,
    numbers: PhantomData<&'a [f32]>,
}

impl Tensor<'_> {
    /// Its numbers and its shape.
    fn read<T: Element>(&self) -> Result<(&[T], Vec<usize>), String> {
        let (mut numbers, mut info, mut dimensions) = (null_mut(), null_mut(), 0usize);
        // SAFETY: GetTensorMutableData, GetTensorTypeAndShape,
        // GetDimensionsCount, GetDimensions and ReleaseTensorTypeAndShapeInfo,
        // on a tensor that outlives the slice; its numbers are as many as
        // its shape says, of the type the model (known by its checksum) gives.
        unsafe {
            call!(self.ort, 51, self.value => Handle, &mut numbers => *mut Handle)?;
            call!(self.ort, 65, self.value => Handle, &mut info => *mut Handle)?;
            call!(self.ort, 61, info => Handle, &mut dimensions => *mut usize)?;
            let mut shape = vec![0i64; dimensions];
            call!(self.ort, 62, info => Handle, shape.as_mut_ptr() => *mut i64, dimensions => usize)?;
            function!(self.ort, 99, fn(Handle))(info);
            let shape: Vec<usize> = shape.into_iter().map(|d| d.max(0) as usize).collect();
            let count = shape.iter().product();
            Ok((
                std::slice::from_raw_parts(numbers.cast::<T>(), count),
                shape,
            ))
        }
    }
}

impl Drop for Tensor<'_> {
    fn drop(&mut self) {
        // SAFETY: ReleaseValue, once.
        unsafe { function!(self.ort, 96, fn(Handle))(self.value) };
    }
}

/// A part of the model, loaded, and the names of what goes in and comes out.
struct Net {
    session: Handle,
    takes: &'static [&'static CStr],
    gives: &'static [&'static CStr],
}

pub struct Engine {
    ort: Ort,
    /// OrtMemoryInfo of the computer's own memory.
    memory: Handle,
    /// OrtRunOptions, which carries the word to stop.
    options: Handle,
    features: Net,
    encoder: Net,
    decoder: Net,
    /// The pieces, by number. The blank is the last.
    pieces: Vec<String>,
}

// SAFETY: the handles are used from one thread at a time, but for the word to
// stop, which ONNX Runtime takes from any.
unsafe impl Send for Engine {}

impl Engine {
    /// The model in <folder>, as `nova dictation setup` puts it there.
    pub fn load(folder: &Path) -> Result<Engine, String> {
        let pieces = pieces(
            &fs::read_to_string(folder.join("vocab.txt")).map_err(|e| format!("vocab.txt: {e}"))?,
        );
        let home =
            CString::new(folder.as_os_str().as_encoded_bytes()).map_err(|e| e.to_string())?;
        let ort = Ort::open()?;
        let (mut env, mut setup) = (null_mut(), null_mut());
        let (mut memory, mut options) = (null_mut(), null_mut());
        // SAFETY: CreateEnv (4: it says only what ends it), CreateSessionOptions,
        // SetSessionGraphOptimizationLevel, SetIntraOpNumThreads,
        // AddSessionConfigEntry, DisableCpuMemArena, CreateCpuMemoryInfo and
        // CreateRunOptions, with values alive for each call.
        unsafe {
            call!(ort, 3, 4 => c_int, c"nova".as_ptr() => *const c_char, &mut env => *mut Handle)?;
            call!(ort, 10, &mut setup => *mut Handle)?;
            // None: optimising takes longer than it saves in one dictation.
            call!(ort, 23, setup => Handle, 0 => c_int)?;
            call!(ort, 24, setup => Handle, cores() => c_int)?;
            // Threads with nothing to do sleep instead of spinning.
            call!(ort, 130, setup => Handle,
                c"session.intra_op.allow_spinning".as_ptr() => *const c_char,
                c"0".as_ptr() => *const c_char)?;
            // The weights are used as they are in the file (weights.rs), not
            // in a copy laid out for speed, and what a hearing needed is given
            // back after it: far less memory for a slightly longer hearing.
            call!(ort, 130, setup => Handle,
                c"session.disable_prepacking".as_ptr() => *const c_char,
                c"1".as_ptr() => *const c_char)?;
            call!(ort, 19, setup => Handle)?;
            call!(ort, 130, setup => Handle,
                c"session.model_external_initializers_file_folder_path".as_ptr() => *const c_char,
                home.as_ptr() => *const c_char)?;
            call!(ort, 69, 1 => c_int, 0 => c_int, &mut memory => *mut Handle)?;
            call!(ort, 39, &mut options => *mut Handle)?;
        }
        let net = |file: &str, takes, gives| -> Result<Net, String> {
            let model = left_out(folder, file).map_err(|e| format!("{file}: {e}"))?;
            let mut session = null_mut();
            // SAFETY: CreateSessionFromArray, which copies the model it is given.
            unsafe {
                call!(ort, 8, env => Handle, model.as_ptr() => *const u8, model.len() => usize,
                    setup => Handle, &mut session => *mut Handle)?;
            }
            Ok(Net {
                session,
                takes,
                gives,
            })
        };
        Ok(Engine {
            ort,
            memory,
            options,
            features: net(
                "nemo128.onnx",
                &[c"waveforms", c"waveforms_lens"],
                &[c"features", c"features_lens"],
            )?,
            encoder: net(
                "encoder-model.int8.onnx",
                &[c"audio_signal", c"length"],
                &[c"outputs", c"encoded_lengths"],
            )?,
            decoder: net(
                "decoder_joint-model.int8.onnx",
                &[
                    c"encoder_outputs",
                    c"targets",
                    c"target_length",
                    c"input_states_1",
                    c"input_states_2",
                ],
                &[c"outputs", c"output_states_1", c"output_states_2"],
            )?,
            pieces,
        })
    }

    fn tensor<'a, T: Element>(
        &self,
        numbers: &'a [T],
        shape: &[i64],
    ) -> Result<Tensor<'a>, String> {
        let mut value = null_mut();
        // SAFETY: CreateTensorWithDataAsOrtValue, over numbers that outlive
        // the tensor and are only read.
        unsafe {
            call!(self.ort, 49, self.memory => Handle,
                numbers.as_ptr().cast_mut().cast() => Handle, size_of_val(numbers) => usize,
                shape.as_ptr() => *const i64, shape.len() => usize,
                T::KIND => c_int, &mut value => *mut Handle)?;
        }
        Ok(Tensor {
            ort: self.ort,
            value,
            numbers: PhantomData,
        })
    }

    fn run(&self, net: &Net, inputs: &[&Tensor]) -> Result<Vec<Tensor<'static>>, String> {
        let names = |names: &[&'static CStr]| names.iter().map(|n| n.as_ptr()).collect::<Vec<_>>();
        let (takes, gives) = (names(net.takes), names(net.gives));
        let inputs: Vec<Handle> = inputs.iter().map(|t| t.value).collect();
        let mut outputs: Vec<Handle> = vec![null_mut(); gives.len()];
        // SAFETY: Run, with as many names as tensors on each side.
        unsafe {
            call!(self.ort, 9, net.session => Handle, self.options => Handle,
                takes.as_ptr() => *const *const c_char, inputs.as_ptr() => *const Handle,
                inputs.len() => usize,
                gives.as_ptr() => *const *const c_char, gives.len() => usize,
                outputs.as_mut_ptr() => *mut Handle)?;
        }
        Ok(outputs
            .into_iter()
            .map(|value| Tensor {
                ort: self.ort,
                value,
                numbers: PhantomData,
            })
            .collect())
    }
}

impl Ear for Engine {
    fn hear(&mut self, samples: &[f32]) -> Result<Vec<Token>, String> {
        // SAFETY: RunOptionsUnsetTerminate: a stop meant for the last hearing.
        unsafe { call!(self.ort, 47, self.options => Handle)? };
        let count = [samples.len() as i64];
        let features = self.run(
            &self.features,
            &[
                &self.tensor(samples, &[1, count[0]])?,
                &self.tensor(&count, &[1])?,
            ],
        )?;
        let encoded = self.run(&self.encoder, &[&features[0], &features[1]])?;
        let (sound, shape) = encoded[0].read::<f32>()?;
        let steps = encoded[1].read::<i64>()?.0[0] as usize;
        let [_, width, stride] = shape[..] else {
            return Err("the speech model is not the one dictation knows".into());
        };
        let blank = self.pieces.len() - 1;
        let (mut last, mut step, mut here) = (blank, 0, 0);
        let mut memory = [0, 1].map(|_| vec![0f32; MEMORY.iter().product::<i64>() as usize]);
        let mut tokens: Vec<Token> = Vec::new();
        while step < steps.min(stride) {
            let now: Vec<f32> = (0..width).map(|i| sound[i * stride + step]).collect();
            let answer = self.run(
                &self.decoder,
                &[
                    &self.tensor(&now, &[1, width as i64, 1])?,
                    &self.tensor(&[last as i32], &[1, 1])?,
                    &self.tensor(&[1i32], &[1])?,
                    &self.tensor(&memory[0], &MEMORY)?,
                    &self.tensor(&memory[1], &MEMORY)?,
                ],
            )?;
            // How likely each piece is, then how many steps to move on.
            let scores = answer[0].read::<f32>()?.0;
            let (pieces, moves) = scores
                .split_at_checked(self.pieces.len())
                .ok_or("the speech model does not go with its words")?;
            let (piece, mut on) = (likeliest(pieces), likeliest(moves));
            if piece != blank {
                tokens.extend(token(&self.pieces[piece], step, on, tokens.last()));
                memory = [
                    answer[1].read::<f32>()?.0.to_vec(),
                    answer[2].read::<f32>()?.0.to_vec(),
                ];
                last = piece;
                here += 1;
            }
            if on == 0 && (piece == blank || here >= PIECES_A_STEP) {
                on = 1;
            }
            if on > 0 {
                here = 0;
            }
            step += on;
        }
        Ok(tokens)
    }

    fn stopper(&self) -> Arc<dyn Fn() + Send + Sync> {
        struct Options(Ort, Handle);
        // SAFETY: the options last as long as the process, and
        // RunOptionsSetTerminate may be called while they are in use.
        unsafe impl Send for Options {}
        unsafe impl Sync for Options {}
        let options = Options(self.ort, self.options);
        Arc::new(move || {
            let options = &options;
            // SAFETY: as above.
            let _ = unsafe { call!(options.0, 46, options.1 => Handle) };
        })
    }
}

/// vocab.txt: a piece and its number a line, in order. What is no word
/// ("<unk>", "<|nospeech|>") is kept as nothing, so that it is never pasted.
fn pieces(text: &str) -> Vec<String> {
    text.lines()
        .filter_map(|line| line.rsplit_once(' '))
        .map(|(piece, _)| match piece {
            p if p.starts_with('<') && p.ends_with('>') => String::new(),
            p => p.to_owned(),
        })
        .collect()
}

/// The token of <piece>, written at <step> and lasting <on> steps. A mark
/// is not said: it is where the word before it ends.
fn token(piece: &str, step: usize, on: usize, before: Option<&Token>) -> Option<Token> {
    let start = step as i64 * STEP;
    let token = |start, end| Token {
        text: piece.to_owned(),
        start,
        end,
    };
    let mark = !piece.is_empty() && piece.chars().all(crate::settle::is_mark);
    match before {
        _ if piece.is_empty() => None,
        Some(before) if mark => Some(token(before.end, before.end)),
        _ => Some(token(start, start + on as i64 * STEP)),
    }
}

fn likeliest(scores: &[f32]) -> usize {
    let best = scores.iter().enumerate().max_by(|a, b| a.1.total_cmp(b.1));
    best.map_or(0, |(i, _)| i)
}

/// Cores, not threads: Parakeet is no faster on a core's second thread, nor
/// on more than eight.
fn cores() -> c_int {
    let allowed = std::thread::available_parallelism().map_or(1, |n| n.get());
    let cores: BTreeSet<String> = (0..1024)
        .map_while(|cpu| {
            let path = format!("/sys/devices/system/cpu/cpu{cpu}/topology/thread_siblings_list");
            fs::read_to_string(path).ok()
        })
        .collect();
    let cores = if cores.is_empty() {
        allowed
    } else {
        cores.len()
    };
    cores.min(allowed).clamp(1, 8) as c_int
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_mark_ends_where_the_word_before_it_does() {
        let word = token("▁Hello", 5, 3, None).unwrap();
        assert_eq!((word.start, word.end), (40, 64));
        let mark = token(",", 9, 4, Some(&word)).unwrap();
        assert_eq!((mark.start, mark.end), (64, 64));
    }

    #[test]
    fn what_is_no_word_is_never_written() {
        let pieces = pieces("<unk> 0\n▁a 1\n<blk> 2\n");
        assert_eq!(pieces, ["", "▁a", ""]);
        assert_eq!(token(&pieces[0], 1, 1, None), None);
    }
}
