options gen2
options _dasllama_internal = true

module dasllama_context_file shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_chat_text   // is_media_position
require dasllama/dasllama_kv_dtype
require dasllama_llm/dasllama_slots
require daslib/fio
require strings

//! A finished conversation in a file: what the slot book knows of it, then the driver's own bytes in one order, its planes' rows, the
//! block drafter's, the states. The file's length and the driver's sizes are checked before a slot is touched.
//!
//!     out.bytes = write_context_header(f, cut, kept)    // then write_bytes(f, at, n) for the planes, the ring, the states
//!     let why = read_context_header(f, path, cut, ctx, vocab, kept)     // "" = `kept` is the file's, and read_bytes takes the rest

let private CONTEXT_MAGIC = int64(0x3230464354584C44ul)     //! "DLXTCF02"
let private MOST_STATES = 1024l
let private LONGEST_HEAD = 4096l

//! How a driver keeps a conversation. Two that differ in any of it cannot read each other's files
struct ContextCut {
    mark : int64                        //! the model's weights and the home's name, hashed
    drafter : int64                     //! a block drafter's weights, hashed; 0 = there is none
    planes : int64                      //! the planes a row lies in, keys' and values'
    row_bytes : int64                   //! ... and its bytes in each
    kept_as : KVDtype = KVDtype.f16     //! ... and what they are
    state_bytes : int64
    ring_row_bytes : int64              //! a block drafter's keys and values of one position, every layer's; 0 = there is none
    ring_rows : int64                   //! ... and the most positions it has them for
}

//! what a file opens with
struct private ContextHeader {
    magic : int64 = CONTEXT_MAGIC
    cut : ContextCut = ContextCut()
    rows : int64
    states : int64
    asked : int64
    ring_lo : int64
    ring_to : int64
    letters : int64                     //! the bytes of the conversation's opening text
    bytes : int64                       //! the whole file's
}

let private HEADER_BYTES = int64(typeinfo sizeof(type<ContextHeader>))

//! the whole file's
def context_bytes(cut : ContextCut; kept : KeptContext) : int64 {
    let rows = long_length(kept.rows)
    let states = long_length(kept.states)
    let ring = (kept.ring_to - kept.ring_lo) * cut.ring_row_bytes
    return HEADER_BYTES + 8l * (rows + 2l * states) + long_length(kept.head) + rows * cut.planes * cut.row_bytes + ring + states * cut.state_bytes
}

def write_context_header(f : file; cut : ContextCut; kept : KeptContext) : int64 {
    var inscope header <- [ContextHeader(cut = cut, rows = long_length(kept.rows), states = long_length(kept.states), asked = kept.asked, ring_lo = kept.ring_lo,
        ring_to = kept.ring_to, letters = long_length(kept.head), bytes = context_bytes(cut, kept))]
    var inscope words : array<int64>
    words |> reserve(long_length(kept.rows) + 2l * long_length(kept.states))
    words |> push_from(kept.rows)
    for (s in kept.states) {
        words |> push(s.at)
        words |> push(s.opening ? 1l : 0l)
    }
    var done = long_fwrite(f, header) + long_fwrite(f, words)
    if (!empty(kept.head)) {
        peek_data(kept.head) $(letters) {
            done += long_fwrite(f, letters)
        }
    }
    return done
}

//! Why the file at `path`, open at its start, is not a conversation this driver takes back, "" = it is, and `kept` is what the slot book
//! is to know of it. `ctx` and `vocab` are the model's
def read_context_header(f : file; path : string; cut : ContextCut; ctx, vocab : int64; var kept : KeptContext) : string {
    var inscope opens <- [ContextHeader(magic = 0l)]
    let h & = unsafe(opens[0])
    let own & = unsafe(h.cut)
    if (long_fread(f, opens) != HEADER_BYTES || h.magic != CONTEXT_MAGIC) return "'{path}' is not a context file of this version"
    if (own.mark != cut.mark) return "another model recorded the file, or another home"
    if (own.kept_as != cut.kept_as) return "the file's keys and values are {own.kept_as}, this model's cache keeps {cut.kept_as}"
    if (own.planes != cut.planes || own.row_bytes != cut.row_bytes || own.state_bytes != cut.state_bytes || own.ring_row_bytes != cut.ring_row_bytes || own.ring_rows != cut.ring_rows || own.drafter != cut.drafter) return "the file was recorded beside another drafter, or none"
    let n = h.rows
    if (n <= 0l || n > ctx) return "the file holds {n} tokens, a stream here {ctx}"
    if (h.states < 1l || h.states > MOST_STATES || h.letters < 0l || h.letters > LONGEST_HEAD || h.ring_lo < 0l || h.ring_to < h.ring_lo || h.ring_to > n || h.ring_to - h.ring_lo > cut.ring_rows) return "'{path}' is damaged"
    var inscope ids <- [for (_ in range64(n)); 0l]
    var inscope states <- [for (_ in range64(2l * h.states)); 0l]
    var inscope letters <- [for (_ in range64(h.letters)); 0u8]
    let took = long_fread(f, ids) + long_fread(f, states) + long_fread(f, letters)
    delete kept
    kept <- KeptContext(rows <- ids, asked = h.asked, head = string(letters), ring_lo = h.ring_lo, ring_to = h.ring_to,
        states <- [for (i in range64(h.states)); SlotState(save = i - 1l, at = states[2l * i], opening = states[2l * i + 1l] != 0l)])
    if (took != 8l * (n + 2l * h.states) + h.letters || h.bytes != context_bytes(cut, kept) || int64(stat(path).size) != h.bytes) return "'{path}' is cut short"
    for (id in kept.rows) {
        return "the file names token {id}, past this model's {vocab}" if (id >= vocab || (id < 0l && !is_media_position(id)))
    }
    for (s in kept.states) {
        return "'{path}' is damaged" if (s.at <= 0l || s.at > n)
    }
    return kept.states[0].at == n ? "" : "'{path}' is damaged"
}

//! `n` of a driver's bytes; the bytes written
def write_bytes(f : file; at : void const?; n : int64) : int64 => _builtin_write64(f, at, n)

def read_bytes(f : file; at : void?; n : int64) : int64 => _builtin_read64(f, at, n)
