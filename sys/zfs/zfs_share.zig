const core = @import("zfs_core.zig");

const Error = core.Error;

// OPEN HANDLES
// Each handle keeps its own dnode copy, and copy-on-write frees the
// blocks a writer replaces, so a second handle with the old dnode would
// touch reused blocks: many readers or one writer, as with DOS sharing.
// A deleted open object is freed when its last handle closes.

const max_handles = 128; // as many as filesystems.zig has open files

const Slot = struct {
    volume: ?*const core.Volume = null, // null: the slot is free
    object: u64 = 0,
    writer: bool = false,
    deleted: bool = false,
    file: ?*core.File = null, // writer handle: the commit stores its dnode
};

var slots = [_]Slot{.{}} ** max_handles;

/// Takes a place for a handle on the object. error.AccessDenied when a writer
/// has it, or when this is a writer and anyone has it.
pub fn acquire(v: *const core.Volume, object: u64, writer: bool, file: ?*core.File) Error!void {
    var free: ?*Slot = null;
    for (&slots) |*s| {
        if (s.volume == null) {
            if (free == null) free = s;
            continue;
        }
        if (s.volume == v and s.object == object and (s.writer or writer)) return error.AccessDenied;
    }
    const slot = free orelse return error.TooManyOpen;
    slot.* = .{ .volume = v, .object = object, .writer = writer, .file = file };
}

/// The handles open for writing on v whose dnode changed: up to out.len of them
pub fn dirtyWriters(v: *const core.Volume, out: []*core.File) usize {
    var n: usize = 0;
    for (&slots) |*s| {
        if (s.volume != v or !s.writer) continue;
        const f = s.file orelse continue;
        if (!f.dirty or n == out.len) continue;
        out[n] = f;
        n += 1;
    }
    return n;
}

/// The handle open for writing on the object, if there is one
pub fn writerOf(v: *const core.Volume, object: u64) ?*core.File {
    for (&slots) |*s| {
        if (s.volume == v and s.object == object and s.writer) return s.file;
    }
    return null;
}

pub fn isWriting(v: *const core.Volume, object: u64) bool {
    for (&slots) |*s| {
        if (s.volume == v and s.object == object and s.writer) return true;
    }
    return false;
}

/// True when it was the last handle of a deleted object (ops.freeDeleted)
pub fn release(v: *const core.Volume, object: u64, writer: bool) bool {
    for (&slots) |*s| {
        if (s.volume == v and s.object == object and s.writer == writer) {
            s.volume = null;
            return s.deleted and !isOpen(v, object);
        }
    }
    return false;
}

pub fn markDeleted(v: *const core.Volume, object: u64) void {
    for (&slots) |*s| {
        if (s.volume == v and s.object == object) s.deleted = true;
    }
}

pub fn isOpen(v: *const core.Volume, object: u64) bool {
    for (&slots) |*s| {
        if (s.volume == v and s.object == object) return true;
    }
    return false;
}

/// The disk went away: its handles are gone with it
pub fn forget(ctx: *const anyopaque) void {
    for (&slots) |*s| {
        if (s.volume) |vol| {
            if (vol.dev.ctx == ctx) s.volume = null;
        }
    }
}
