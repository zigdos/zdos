// UNDO AND REDO for ZDOS's programs: a history of the program's own
// changes, of its own type Cmd, undone and redone in order. A change
// may join the one before (letters typed: one word); changes between
// begin and end undo as one; the saved point says whether the
// work is modified; at most limit kept, the oldest dropped.
//
// Cmd's functions (ctx: whatever the program passes to undo, redo):
//   fn undo(*Cmd, ctx) void, fn redo(*Cmd, ctx) void
//   fn merge(*Cmd, next: *Cmd) bool  (optional: true, next taken in)
//   fn deinit(*Cmd) void              (optional: its memory freed)
// A change is pushed after the program made it.
const std = @import("std");
const zdos = @import("zdos.zig");

const a = zdos.allocator;

pub fn Stack(comptime Cmd: type) type {
    return struct {
        const Self = @This();
        const Entry = struct { cmd: Cmd, group: u32 = 0 };

        entries: std.ArrayListUnmanaged(Entry) = .empty,
        done: usize = 0, // entries[0..done] made, the rest undone
        limit: usize = 1000,
        saved: ?usize = 0, // done when saved (null: that one gone)
        depth: u32 = 0, // begin's without end
        group: u32 = 0, // the open group's
        next_group: u32 = 1,
        sealed: bool = false, // the next push joins nothing

        pub fn deinit(self: *Self) void {
            for (self.entries.items) |*e| free(&e.cmd);
            self.entries.deinit(a);
            self.* = .{};
        }

        fn free(c: *Cmd) void {
            if (@hasDecl(Cmd, "deinit")) c.deinit();
        }

        pub fn canUndo(self: *const Self) bool {
            return self.done > 0;
        }

        pub fn canRedo(self: *const Self) bool {
            return self.done < self.entries.items.len;
        }

        // Changed since markSaved (or since the start)
        pub fn modified(self: *const Self) bool {
            return self.saved != self.done;
        }

        pub fn markSaved(self: *Self) void {
            self.saved = self.done;
            self.sealed = true;
        }

        // The next change starts its own step (the caret moved)
        pub fn seal(self: *Self) void {
            self.sealed = true;
        }

        // Changes until end: one step
        pub fn begin(self: *Self) void {
            if (self.depth == 0) {
                self.group = self.next_group;
                self.next_group +%= 1;
                if (self.next_group == 0) self.next_group = 1;
            }
            self.depth += 1;
        }

        pub fn end(self: *Self) void {
            if (self.depth == 0) return;
            self.depth -= 1;
            if (self.depth == 0) {
                self.group = 0;
                self.sealed = true;
                self.trim();
            }
        }

        // A change made: the undone ones after it dropped; joined to
        // the last if Cmd's merge takes it. Out of memory: freed, not
        // kept (undo can't reach it)
        pub fn push(self: *Self, cmd_in: Cmd) void {
            var cmd = cmd_in;
            // the undone ones can't be redone now:
            for (self.entries.items[self.done..]) |*e| free(&e.cmd);
            self.entries.shrinkRetainingCapacity(self.done);
            if (self.saved) |sv| if (sv > self.done) {
                self.saved = null;
            };
            if (@hasDecl(Cmd, "merge") and !self.sealed and self.depth == 0 and self.done > 0 and self.saved != self.done) {
                const last = &self.entries.items[self.done - 1];
                if (last.group == 0 and last.cmd.merge(&cmd)) return;
            }
            self.sealed = false;
            self.entries.append(a, .{ .cmd = cmd, .group = self.group }) catch {
                free(&cmd);
                return;
            };
            self.done += 1;
            if (self.depth == 0) self.trim();
        }

        // The oldest past limit dropped (whole groups)
        fn trim(self: *Self) void {
            while (self.entries.items.len > self.limit and self.done > 0) {
                const g = self.entries.items[0].group;
                var n: usize = 1;
                if (g != 0) {
                    while (n < self.done and self.entries.items[n].group == g) n += 1;
                }
                for (self.entries.items[0..n]) |*e| free(&e.cmd);
                std.mem.copyForwards(Entry, self.entries.items[0 .. self.entries.items.len - n], self.entries.items[n..]);
                self.entries.shrinkRetainingCapacity(self.entries.items.len - n);
                self.done -= n;
                self.saved = if (self.saved) |sv| (if (sv >= n) sv - n else null) else null;
            }
        }

        // The last step undone; false: none
        pub fn undo(self: *Self, ctx: anytype) bool {
            if (self.done == 0 or self.depth > 0) return false;
            const g = self.entries.items[self.done - 1].group;
            while (self.done > 0) {
                self.done -= 1;
                self.entries.items[self.done].cmd.undo(ctx);
                if (g == 0 or self.done == 0 or self.entries.items[self.done - 1].group != g) break;
            }
            self.sealed = true;
            return true;
        }

        // The next undone step made again; false: none
        pub fn redo(self: *Self, ctx: anytype) bool {
            if (self.done == self.entries.items.len or self.depth > 0) return false;
            const g = self.entries.items[self.done].group;
            while (self.done < self.entries.items.len) {
                self.entries.items[self.done].cmd.redo(ctx);
                self.done += 1;
                if (g == 0 or self.done == self.entries.items.len or self.entries.items[self.done].group != g) break;
            }
            self.sealed = true;
            return true;
        }

        // Nothing to undo or redo (a new document), saved as it is
        pub fn clear(self: *Self) void {
            for (self.entries.items) |*e| free(&e.cmd);
            self.entries.clearRetainingCapacity();
            self.done = 0;
            self.saved = 0;
            self.depth = 0;
            self.group = 0;
            self.sealed = false;
        }
    };
}
