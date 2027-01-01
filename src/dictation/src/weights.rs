//! A model without its weights, for ONNX Runtime to map them out of the file
//! they are in. Read in, they are this process's own memory; mapped, they are
//! the file's own pages, which Linux takes back where memory is short, and has
//! at hand for the next dictation where it is not.
//!
//! ONNX lets a tensor say "my numbers are in that file, from this byte", and
//! nothing stops that file from being the model itself. Only the layout of
//! protobuf is read for it: a message is fields, each with its number, its
//! wire type and its value.

use std::ffi::c_int;
use std::fs::File;
use std::io::{self, BufReader, ErrorKind, Read};
use std::os::fd::AsRawFd;
use std::path::Path;
use std::thread;

extern "C" {
    fn posix_fadvise(file: c_int, from: i64, length: i64, advice: c_int) -> c_int;
}
const WILL_NEED: c_int = 3;
/// How much Linux reads for one such call, at the least.
const AT_ONCE: usize = 128 * 1024;

/// Weights smaller than this stay in the model.
const LARGE: u64 = 4096;

/// The messages on the way to the weights.
#[derive(Clone, Copy, PartialEq)]
enum Message {
    Model,
    Graph,
    Tensor,
}

// Fields by their numbers in onnx.proto.
const GRAPH: u64 = 7;
const INITIALIZER: u64 = 5;
const DATA_TYPE: u64 = 2;
const RAW_DATA: u64 = 9;
const EXTERNAL_DATA: u64 = 13;
const DATA_LOCATION: u64 = 14;

/// The data types of one byte each, UINT8 and INT8: those may start at any
/// byte of a file.
const BYTES: [u64; 2] = [2, 3];

struct Model<'a> {
    file: BufReader<File>,
    name: &'a str,
    at: u64,
    size: u64,
}

fn number(out: &mut Vec<u8>, mut value: u64) {
    while value >= 0x80 {
        out.push(value as u8 | 0x80);
        value >>= 7;
    }
    out.push(value as u8);
}

/// A field that holds bytes.
fn field(out: &mut Vec<u8>, field: u64, bytes: &[u8]) {
    number(out, (field << 3) | 2);
    number(out, bytes.len() as u64);
    out.extend_from_slice(bytes);
}

impl Model<'_> {
    fn bytes(&mut self, count: u64) -> io::Result<Vec<u8>> {
        let mut bytes = Vec::new();
        self.file.by_ref().take(count).read_to_end(&mut bytes)?;
        self.at += count;
        if bytes.len() as u64 != count {
            return Err(ErrorKind::UnexpectedEof.into());
        }
        Ok(bytes)
    }

    fn number(&mut self) -> io::Result<u64> {
        let mut value = 0;
        for shift in (0..64).step_by(7) {
            let mut byte = [0];
            self.file.read_exact(&mut byte)?;
            self.at += 1;
            value |= u64::from(byte[0] & 0x7f) << shift;
            if byte[0] < 0x80 {
                return Ok(value);
            }
        }
        Err(ErrorKind::InvalidData.into())
    }

    /// The <message> that goes on until <end>, its large weights left out.
    fn without_weights(&mut self, message: Message, end: u64) -> io::Result<Vec<u8>> {
        let mut out = Vec::new();
        let mut of_bytes = false;
        while self.at < end {
            let tag = self.number()?;
            let (name, wire) = (tag >> 3, tag & 7);
            if wire != 2 {
                number(&mut out, tag);
            }
            match wire {
                0 => {
                    let value = self.number()?;
                    number(&mut out, value);
                    if message == Message::Tensor && name == DATA_TYPE {
                        of_bytes = BYTES.contains(&value);
                    }
                }
                1 => out.extend(self.bytes(8)?),
                5 => out.extend(self.bytes(4)?),
                2 => {
                    let length = self.number()?;
                    let inside = match (message, name) {
                        (Message::Model, GRAPH) => Some(Message::Graph),
                        (Message::Graph, INITIALIZER) => Some(Message::Tensor),
                        (Message::Tensor, RAW_DATA) if of_bytes && length >= LARGE => {
                            self.leave_out(&mut out, length)?;
                            continue;
                        }
                        _ => None,
                    };
                    let bytes = match inside {
                        Some(message) => self.without_weights(message, self.at + length)?,
                        None => self.bytes(length)?,
                    };
                    field(&mut out, name, &bytes);
                }
                _ => return Err(ErrorKind::InvalidData.into()),
            }
        }
        Ok(out)
    }

    /// Passes over the next <length> bytes, which are a tensor's numbers, and
    /// has the tensor say where they are instead.
    fn leave_out(&mut self, tensor: &mut Vec<u8>, length: u64) -> io::Result<()> {
        for (key, value) in [
            ("location", self.name),
            ("offset", &self.at.to_string()),
            ("length", &length.to_string()),
        ] {
            let mut entry = Vec::new();
            field(&mut entry, 1, key.as_bytes());
            field(&mut entry, 2, value.as_bytes());
            field(tensor, EXTERNAL_DATA, &entry);
        }
        number(tensor, DATA_LOCATION << 3);
        number(tensor, 1);
        self.at += length;
        if self.at > self.size {
            return Err(ErrorKind::UnexpectedEof.into());
        }
        self.file.seek_relative(length as i64)
    }
}

/// Gets a file off the disk while the user still speaks, not as the first
/// words are heard.
fn read_ahead(file: File, size: u64) {
    thread::spawn(move || {
        for from in (0..size).step_by(AT_ONCE) {
            // SAFETY: a system call, on a file that is open.
            unsafe { posix_fadvise(file.as_raw_fd(), from as i64, AT_ONCE as i64, WILL_NEED) };
        }
    });
}

/// The model in <folder>/<name>, its large weights told by their place in
/// that file.
pub fn left_out(folder: &Path, name: &str) -> io::Result<Vec<u8>> {
    let file = File::open(folder.join(name))?;
    let size = file.metadata()?.len();
    read_ahead(file.try_clone()?, size);
    let mut model = Model {
        file: BufReader::with_capacity(1 << 16, file),
        name,
        at: 0,
        size,
    };
    model.without_weights(Message::Model, size)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A tensor of <kind> with these numbers, named.
    fn tensor(kind: u64, numbers: &[u8]) -> Vec<u8> {
        let mut tensor = Vec::new();
        number(&mut tensor, 1 << 3);
        number(&mut tensor, numbers.len() as u64);
        number(&mut tensor, DATA_TYPE << 3);
        number(&mut tensor, kind);
        field(&mut tensor, 8, b"weight");
        field(&mut tensor, RAW_DATA, numbers);
        tensor
    }

    fn model(tensors: &[Vec<u8>]) -> Vec<u8> {
        let mut graph = Vec::new();
        field(&mut graph, 1, b"a node");
        for tensor in tensors {
            field(&mut graph, INITIALIZER, tensor);
        }
        field(&mut graph, 2, b"the graph");
        let mut model = Vec::new();
        number(&mut model, 1 << 3);
        number(&mut model, 8);
        field(&mut model, GRAPH, &graph);
        model
    }

    fn left_out_of(model: &[u8]) -> io::Result<Vec<u8>> {
        let dir = nova_sd::testing::scratch("dictation-weights");
        std::fs::write(dir.join("m.onnx"), model).unwrap();
        left_out(dir.path(), "m.onnx")
    }

    #[test]
    fn large_weights_are_left_in_the_file_and_told_by_their_place() {
        let weights: Vec<u8> = (0..5000).map(|i| i as u8).collect();
        let whole = model(&[tensor(3, &weights), tensor(3, b"few"), tensor(1, &weights)]);
        let at = whole.windows(5000).position(|w| w == weights).unwrap();

        let mut out = Vec::new();
        number(&mut out, 1 << 3);
        number(&mut out, 5000);
        number(&mut out, DATA_TYPE << 3);
        number(&mut out, 3);
        field(&mut out, 8, b"weight");
        for (key, value) in [
            ("location", "m.onnx"),
            ("offset", &at.to_string()),
            ("length", "5000"),
        ] {
            let mut entry = Vec::new();
            field(&mut entry, 1, key.as_bytes());
            field(&mut entry, 2, value.as_bytes());
            field(&mut out, EXTERNAL_DATA, &entry);
        }
        out.extend([(DATA_LOCATION << 3) as u8, 1]);
        // Floats have to start at a multiple of four, and stay.
        let expected = model(&[out, tensor(3, b"few"), tensor(1, &weights)]);
        assert!(left_out_of(&whole).unwrap() == expected);
    }

    #[test]
    fn a_file_cut_short_is_an_error() {
        let whole = model(&[tensor(3, &[7; 5000])]);
        assert!(left_out_of(&whole[..whole.len() - 1]).is_err());
        assert!(left_out_of(b"not a model").is_err());
    }
}
