const std = @import("std");
const core = @import("zfs_core.zig");

// Block cache for ZFS blocks as they are on disk (compressed), keyed by
// device ctx, LBA, and physical size. LRU and write-through: what is
// written is put here. Sizes are multiples of 512, in contiguous runs of a
// fixed 256 KiB pool of 512-byte units. Blocks bigger than max_cached
// (file data) are not kept.
// A slice from read() or store() is valid until the next cache call.

const cache_unit_size: u32 = 512;
const cache_units: usize = 512; // 256 KiB total
const cache_slots: usize = 256;
const cache_hash_slots: usize = 512;
const max_cached: usize = 32 * 1024;

const Slot = struct {
    ctx: ?*const anyopaque = null,
    lba: u64 = 0,
    size: u32 = 0,
    unit_start: u16 = 0,
    unit_count: u16 = 0,
    hash_next: ?u16 = null,
    lru_prev: ?u16 = null,
    lru_next: ?u16 = null,
    in_lru: bool = false,
};

var cache = [_]Slot{Slot{}} ** cache_slots;
var cache_hash = [_]?u16{null} ** cache_hash_slots;
var lru_front: ?u16 = null;
var lru_rear: ?u16 = null;
var cache_storage: [cache_units * cache_unit_size]u8 align(8) = undefined;
var cache_units_used = [_]bool{false} ** cache_units;
var cache_entry_count: usize = 0;
var next_free_slot: usize = 0;
var next_storage_unit: usize = 0;

fn cacheSlotIndex(s: *Slot) u16 {
    const offset = @intFromPtr(s) - @intFromPtr(&cache[0]);
    return @intCast(offset / @sizeOf(Slot));
}

fn cacheBucket(ctx: *const anyopaque, lba: u64, size: u32) usize {
    var hash: u64 = @intCast(@intFromPtr(ctx));
    hash ^= lba +% 0x9E3779B97F4A7C15 +% (hash << 6) +% (hash >> 2);
    hash ^= @as(u64, size) *% 0xBF58476D1CE4E5B9;
    hash ^= hash >> 30;
    hash *%= 0xBF58476D1CE4E5B9;
    hash ^= hash >> 27;
    return @intCast(hash & (cache_hash_slots - 1));
}

fn hashInsert(s: *Slot) void {
    const bucket = cacheBucket(s.ctx.?, s.lba, s.size);
    const index = cacheSlotIndex(s);
    s.hash_next = cache_hash[bucket];
    cache_hash[bucket] = index;
}

fn hashRemove(s: *Slot) void {
    const ctx = s.ctx orelse return;
    const bucket = cacheBucket(ctx, s.lba, s.size);
    const index = cacheSlotIndex(s);
    var link = &cache_hash[bucket];
    while (link.*) |at| {
        if (at == index) {
            link.* = s.hash_next;
            s.hash_next = null;
            return;
        }
        link = &cache[at].hash_next;
    }
}

fn lruRemove(s: *Slot) void {
    if (!s.in_lru) return;
    if (s.lru_prev) |prev| cache[prev].lru_next = s.lru_next else lru_front = s.lru_next;
    if (s.lru_next) |next| cache[next].lru_prev = s.lru_prev else lru_rear = s.lru_prev;
    s.lru_prev = null;
    s.lru_next = null;
    s.in_lru = false;
}

pub fn touchCache(s: *Slot) void {
    if (s.ctx == null) return;
    if (s.in_lru) lruRemove(s);
    const index = cacheSlotIndex(s);
    s.lru_prev = lru_rear;
    s.lru_next = null;
    s.in_lru = true;
    if (lru_rear) |rear| {
        cache[rear].lru_next = index;
    } else {
        lru_front = index;
    }
    lru_rear = index;
}

fn invalidateSlot(s: *Slot) void {
    if (s.ctx != null) cache_entry_count -= 1;
    hashRemove(s);
    lruRemove(s);
    const start: usize = @intCast(s.unit_start);
    const end = start + @as(usize, @intCast(s.unit_count));
    for (start..end) |unit| cache_units_used[unit] = false;
    s.* = .{};
}

pub fn slotData(s: *Slot) []u8 {
    const start = @as(usize, @intCast(s.unit_start)) * cache_unit_size;
    return cache_storage[start..][0..@intCast(s.size)];
}

fn findStorageRunIn(begin: usize, end: usize, units: usize) ?u16 {
    var start = begin;
    while (start + units <= end) {
        var offset: usize = 0;
        while (offset < units and !cache_units_used[start + offset]) : (offset += 1) {}
        if (offset == units) return @intCast(start);
        start += offset + 1;
    }
    return null;
}

fn findStorageRun(units: usize) ?u16 {
    if (units == 0 or units > cache_units) return null;
    return findStorageRunIn(next_storage_unit, cache_units, units) orelse
        findStorageRunIn(0, next_storage_unit, units);
}

fn freeSlot(size: u32) core.Error!*Slot {
    if (size == 0 or size % cache_unit_size != 0 or size > core.max_block) return error.DeviceError;
    const units: usize = @intCast(size / cache_unit_size);
    while (true) {
        var empty: ?*Slot = null;
        if (cache_entry_count < cache_slots) {
            for (0..cache_slots) |offset| {
                const index = (next_free_slot + offset) % cache_slots;
                const s = &cache[index];
                if (s.ctx == null and s.unit_count == 0) {
                    empty = s;
                    next_free_slot = (index + 1) % cache_slots;
                    break;
                }
            }
        }
        if (empty) |s| {
            if (findStorageRun(units)) |start| {
                s.unit_start = start;
                s.unit_count = @intCast(units);
                s.size = size;
                const first: usize = @intCast(start);
                for (first..first + units) |unit| cache_units_used[unit] = true;
                next_storage_unit = if (first + units < cache_units) first + units else 0;
                return s;
            }
        }
        const victim = if (lru_front) |index| &cache[index] else return error.DeviceError;
        invalidateSlot(victim);
    }
}

pub fn cached(ctx: *const anyopaque, abs_lba: u64, size: u32) ?*Slot {
    const bucket = cacheBucket(ctx, abs_lba, size);
    var link = cache_hash[bucket];
    while (link) |at| {
        const s = &cache[at];
        if (s.ctx == ctx and s.lba == abs_lba and s.size == size) return s;
        link = s.hash_next;
    }
    return null;
}

/// The block as a slice into cache storage, read from disk on a miss.
/// The slice is valid until the next cache call.
pub fn read(dev: core.Device, abs_lba: u64, size: u32) core.Error![]u8 {
    if (size == 0 or size % cache_unit_size != 0 or size > core.max_block) return error.DeviceError;
    if (cached(dev.ctx, abs_lba, size)) |s| {
        touchCache(s);
        return slotData(s);
    }
    const s = try freeSlot(size);
    try core.devRead(dev, abs_lba, size / 512, slotData(s));
    s.ctx = dev.ctx;
    s.lba = abs_lba;
    cache_entry_count += 1;
    hashInsert(s);
    touchCache(s);
    return slotData(s);
}

/// Stores data in the cache at abs_lba and returns its slot. Best effort:
/// null when the cache is full or the size is invalid.
pub fn store(dev: core.Device, abs_lba: u64, data: []const u8) ?*Slot {
    if (data.len > max_cached) return null;
    const s = freeSlot(@intCast(data.len)) catch return null;
    @memcpy(slotData(s), data);
    s.ctx = dev.ctx;
    s.lba = abs_lba;
    cache_entry_count += 1;
    hashInsert(s);
    touchCache(s);
    return s;
}

/// What was just written at abs_lba: replaces what the cache had there
pub fn put(dev: core.Device, abs_lba: u64, data: []const u8) void {
    invalidate(dev.ctx, abs_lba, @intCast(data.len));
    _ = store(dev, abs_lba, data);
}

/// Drops any cached block at abs_lba (after a devWrite overwrote it)
pub fn invalidate(ctx: *const anyopaque, abs_lba: u64, size: u32) void {
    if (cached(ctx, abs_lba, size)) |s| invalidateSlot(s);
}

/// Drops all cached blocks of the device
pub fn forget(ctx: *const anyopaque) void {
    for (&cache) |*s| {
        if (s.ctx == ctx) invalidateSlot(s);
    }
}

/// Cache entries in use (for debugging and telemetry)
pub fn entryCount() usize {
    return cache_entry_count;
}
