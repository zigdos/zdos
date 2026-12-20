// Task switching for tasks.zig (platform.switching), by CPU:
// switch_<CPU>.zig
const builtin = @import("builtin");

const impl = switch (builtin.cpu.arch) {
    .x86_64 => @import("switch_x86_64.zig"),
    .aarch64 => @import("switch_arm64.zig"),
    .riscv64 => @import("switch_riscv64.zig"),
    else => @compileError("metal: no support for this CPU"),
};

// Why the scheduler is called: a task gives the CPU up, the
// timer's tick, or a device's interrupt
// (whose handler may have woken a task)
pub const Why = enum(u8) { yield, tick, irq };

// The scheduler: the interrupted task's saved state (sp), why,
// and whether it was running its program's code (it may be
// preempted only there); the state to resume
pub const Callback = *const fn (sp: usize, why: Why, in_program: bool) usize;
// start(callback, done): done runs after
// each switch, on the new task's stack

pub const setImage = impl.setImage;
// Several cores running tasks: a core's number (setCoreIndex
// before it runs any), another core joining (startCore: false
// if it can't tick), waking an idle core (kick)
pub const coreIndex = impl.coreIndex;
// Windows thread blocks (TEB): x86_64's GS base
pub const windows_block = @hasDecl(impl, "setWindowsBlock");
pub const setWindowsBlock = if (windows_block) impl.setWindowsBlock else struct {
    fn none(_: usize) void {}
}.none;
pub const setCoreIndex = impl.setCoreIndex;
pub const startCore = impl.startCore;
pub const kick = impl.kick;
// Another state on the task's stack below `sp`, which calls
// f(arg) when resumed (signals delivered to
// a program between two of its instructions)
pub const pushCall = impl.pushCall;
pub const start = impl.start;
pub const newContext = impl.newContext;
pub const yield = impl.yield;
pub const disable = impl.disable;
pub const restore = impl.restore;
pub const idle = impl.idle;
// How idle cores wait (/dev/latmode): hlt, mwait or poll on
// x86; wfi, wfe or poll on ARM64; wfi or poll on RISC-V
pub const idle_modes = @hasDecl(impl, "setIdleMode");
pub const IdleMode = if (idle_modes) impl.IdleMode else enum(u8) { hlt };
pub const idleMode = if (idle_modes) impl.idleMode else struct {
    fn none() IdleMode {
        return .hlt;
    }
}.none;
pub const setIdleMode = if (idle_modes) impl.setIdleMode else struct {
    fn none(_: IdleMode) IdleMode {
        return .hlt;
    }
}.none;
// This core's next timer interrupt at a nanos() value (null:
// none), set after each switch:
// deadlines instead of a periodic tick
pub const armTimer = impl.armTimer;
