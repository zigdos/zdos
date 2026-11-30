// Stack-internal timers implementation.
// This file includes timer callbacks for stack-internal timers as well as
// functions to set up or stop timers and check for expired timers.
//
// Timer implementations
const arch_z = @import("../arch.zig");
const memp_z = @import("memp.zig");
const pbuf_z = @import("pbuf.zig");
const tcp_z = @import("tcp.zig");
const dns_z = @import("dns.zig");
const ip4_frag_z = @import("ipv4/ip4_frag.zig");
const etharp_z = @import("ipv4/etharp.zig");
const dhcp_z = @import("ipv4/dhcp.zig");

// Function prototype for a stack-internal timer function that has to be
// called at a defined interval
pub const lwip_cyclic_timer_handler = *const fn () void;

// This struct contains information about a stack-internal timer function
// that has to be called at a defined interval
pub const lwip_cyclic_timer = struct {
    interval_ms: u32,
    handler: lwip_cyclic_timer_handler,
};

// Function prototype for a timeout callback function. Register such a function
// using sys_timeout().
//
// @param arg Additional argument to pass to the function - set up by sys_timeout()
pub const sys_timeout_handler = *const fn (arg: ?*anyopaque) void;

pub const sys_timeo = struct {
    next: ?*sys_timeo,
    time: u32,
    h: ?sys_timeout_handler,
    arg: ?*anyopaque,
};

// This array contains all stack-internal cyclic timers. To get the number of
// timers, use LWIP_ARRAYSIZE()
pub const lwip_cyclic_timers = [_]lwip_cyclic_timer{
    // The TCP timer is a special case: it does not have to run always and
    // is triggered to start from TCP using tcp_timer_needed()
    .{ .interval_ms = tcp_z.TCP_TMR_INTERVAL, .handler = tcp_z.tcp_tmr },
    .{ .interval_ms = ip4_frag_z.IP_TMR_INTERVAL, .handler = ip4_frag_z.ip_reass_tmr },
    .{ .interval_ms = etharp_z.ARP_TMR_INTERVAL, .handler = etharp_z.etharp_tmr },
    .{ .interval_ms = dhcp_z.DHCP_COARSE_TIMER_MSECS, .handler = dhcp_z.dhcp_coarse_tmr },
    .{ .interval_ms = dhcp_z.DHCP_FINE_TIMER_MSECS, .handler = dhcp_z.dhcp_fine_tmr },
    .{ .interval_ms = dns_z.DNS_TMR_INTERVAL, .handler = dns_z.dns_tmr },
};

// The one and only timeout list
var next_timeout: ?*sys_timeo = null;
var timeouts_last_time: u32 = 0;

// global variable that shows if the tcp timer is currently scheduled or not
var tcpip_tcp_timer_active: bool = false;

// Timer callback function that calls tcp_tmr() and reschedules itself.
//
// @param arg unused argument
fn tcpip_tcp_timer(arg: ?*anyopaque) void {
    _ = arg;

    // call TCP timer handler
    tcp_z.tcp_tmr();
    // timer still needed?
    if (tcp_z.tcp_active_pcbs != null or tcp_z.tcp_tw_pcbs != null) {
        // restart timer
        sys_timeout(tcp_z.TCP_TMR_INTERVAL, tcpip_tcp_timer, null);
    } else {
        // disable timer
        tcpip_tcp_timer_active = false;
    }
}

// Called from TCP_REG when registering a new PCB:
// the reason is to have the TCP timer only running when
// there are active (or time-wait) PCBs.
pub fn tcp_timer_needed() void {
    // timer is off but needed again?
    if (!tcpip_tcp_timer_active and (tcp_z.tcp_active_pcbs != null or tcp_z.tcp_tw_pcbs != null)) {
        // enable and start timer
        tcpip_tcp_timer_active = true;
        sys_timeout(tcp_z.TCP_TMR_INTERVAL, tcpip_tcp_timer, null);
    }
}

// Timer callback function that calls mld6_tmr() and reschedules itself.
//
// @param arg unused argument
fn cyclic_timer(arg: ?*anyopaque) void {
    const cyclic: *const lwip_cyclic_timer = @ptrCast(@alignCast(arg));
    cyclic.handler();
    sys_timeout(cyclic.interval_ms, cyclic_timer, arg);
}

// Initialize this module
pub fn sys_timeouts_init() void {
    // tcp_tmr() at index 0 is started on demand
    var i: usize = 1;
    while (i < lwip_cyclic_timers.len) : (i += 1) {
        // we have to cast via size_t to get rid of const warning
        // (this is OK as cyclic_timer() casts back to const*
        sys_timeout(lwip_cyclic_timers[i].interval_ms, cyclic_timer, @constCast(&lwip_cyclic_timers[i]));
    }

    // Initialise timestamp for sys_check_timeouts
    timeouts_last_time = arch_z.sys_now();
}

// Create a one-shot timer (aka timeout). Timeouts are processed in the
// following cases:
// - while waiting for a message using sys_timeouts_mbox_fetch()
// - by calling sys_check_timeouts() (NO_SYS==1 only)
//
// @param msecs time in milliseconds after that the timer should expire
// @param handler callback function to call when msecs have elapsed
// @param arg argument to pass to the callback function
pub fn sys_timeout(msecs: u32, handler: sys_timeout_handler, arg: ?*anyopaque) void {
    var diff: u32 = undefined;

    const timeout: *sys_timeo = @ptrCast(@alignCast(memp_z.memp_malloc(memp_z.MEMP_SYS_TIMEOUT) orelse {
        arch_z.LWIP_ASSERT("sys_timeout: timeout != NULL, pool MEMP_SYS_TIMEOUT is empty", false, @src());
        return;
    }));

    const now = arch_z.sys_now();
    if (next_timeout == null) {
        diff = 0;
        timeouts_last_time = now;
    } else {
        diff = now -% timeouts_last_time;
    }

    timeout.next = null;
    timeout.h = handler;
    timeout.arg = arg;
    timeout.time = msecs +% diff;

    if (next_timeout == null) {
        next_timeout = timeout;
        return;
    }

    if (next_timeout.?.time > msecs) {
        next_timeout.?.time -= msecs;
        timeout.next = next_timeout;
        next_timeout = timeout;
    } else {
        var t = next_timeout;
        while (t != null) : (t = t.?.next) {
            timeout.time -%= t.?.time;
            if (t.?.next == null or t.?.next.?.time > timeout.time) {
                if (t.?.next != null) {
                    t.?.next.?.time -= timeout.time;
                } else if (timeout.time > msecs) {
                    // If this is the case, 'timeouts_last_time' and 'now' differs too much.
                    // This can be due to sys_check_timeouts() not being called at the right
                    // times, but also when stopping in a breakpoint. Anyway, let's assume
                    // this is not wanted, so add the first timer's time instead of 'diff'
                    timeout.time = msecs + next_timeout.?.time;
                }
                timeout.next = t.?.next;
                t.?.next = timeout;
                break;
            }
        }
    }
}

// Go through timeout list (for this task only) and remove the first matching
// entry (subsequent entries remain untouched), even though the timeout has not
// triggered yet.
//
// @param handler callback function that would be called by the timeout
// @param arg callback argument that would be passed to handler
pub fn sys_untimeout(handler: sys_timeout_handler, arg: ?*anyopaque) void {
    if (next_timeout == null) {
        return;
    }

    var t = next_timeout;
    var prev_t: ?*sys_timeo = null;
    while (t != null) {
        if ((t.?.h == handler) and (t.?.arg == arg)) {
            // We have a match
            // Unlink from previous in list
            if (prev_t == null) {
                next_timeout = t.?.next;
            } else {
                prev_t.?.next = t.?.next;
            }
            // If not the last one, add time of this one back to next
            if (t.?.next != null) {
                t.?.next.?.time += t.?.time;
            }
            memp_z.memp_free(memp_z.MEMP_SYS_TIMEOUT, t);
            return;
        }
        prev_t = t;
        t = t.?.next;
    }
    return;
}

// Handle timeouts for NO_SYS==1 (i.e. without using
// tcpip_thread/sys_timeouts_mbox_fetch(). Uses sys_now() to call timeout
// handler functions when timeouts expire.
//
// Must be called periodically from your main loop.
pub fn sys_check_timeouts() void {
    if (next_timeout != null) {
        var tmptimeout: ?*sys_timeo = undefined;
        var diff: u32 = undefined;
        var handler: ?sys_timeout_handler = undefined;
        var arg: ?*anyopaque = undefined;
        var had_one: bool = undefined;

        const now = arch_z.sys_now();
        // this cares for wraparounds
        diff = now -% timeouts_last_time;
        while (true) {
            pbuf_z.PBUF_CHECK_FREE_OOSEQ();
            had_one = false;
            tmptimeout = next_timeout;
            if (tmptimeout != null and (tmptimeout.?.time <= diff)) {
                // timeout has expired
                had_one = true;
                timeouts_last_time +%= tmptimeout.?.time;
                diff -= tmptimeout.?.time;
                next_timeout = tmptimeout.?.next;
                handler = tmptimeout.?.h;
                arg = tmptimeout.?.arg;
                memp_z.memp_free(memp_z.MEMP_SYS_TIMEOUT, tmptimeout);
                if (handler != null) {
                    handler.?(arg);
                }
            }
            // repeat until all expired timers have been called
            if (!had_one) break;
        }
    }
}

// Set back the timestamp of the last call to sys_check_timeouts()
// This is necessary if sys_check_timeouts() hasn't been called for a long
// time (e.g. while saving energy) to prevent all timer functions of that
// period being called.
pub fn sys_restart_timeouts() void {
    timeouts_last_time = arch_z.sys_now();
}

// Return the time left before the next timeout is due. If no timeouts are
// enqueued, returns 0xffffffff
pub fn sys_timeouts_sleeptime() u32 {
    var diff: u32 = undefined;
    if (next_timeout == null) {
        return 0xffffffff;
    }
    diff = arch_z.sys_now() -% timeouts_last_time;
    if (diff > next_timeout.?.time) {
        return 0;
    } else {
        return next_timeout.?.time - diff;
    }
}
