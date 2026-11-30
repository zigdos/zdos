// DNS - host name to IP address resolver.
//
// Implements a DNS host name to IP address resolver.
//
// The lwIP DNS resolver functions are used to lookup a host name and
// map it to a numerical IP address. It maintains a list of resolved
// hostnames that can be queried with the dns_lookup() function.
// New hostnames can be resolved using the dns_query() function.
//
// The lwIP version of the resolver also adds a non-blocking version of
// gethostbyname() that will work with a raw API application. This function
// checks for an IP address string first and converts it if it is valid.
// gethostbyname() then does a dns_lookup() to see if the name is
// already in the table. If so, the IP is returned. If not, a query is
// issued and the function returns with a ERR_INPROGRESS status. The app
// using the dns client must then go into a waiting state.
//
// Once a hostname has been resolved (or found to be non-existent),
// the resolver code calls a specified callback function (which
// must be implemented by the module that uses the resolver).
//
// Multicast DNS queries are supported for names ending on ".local".
// However, only "One-Shot Multicast DNS Queries" are supported (RFC 6762
// chapter 5.1), this is not a fully compliant implementation of continuous
// mDNS querying!
//
// All functions must be called from TCPIP thread.
//
// Port to lwIP from uIP
// by Jim Pettinato April 2007
//
// security fixes and more by Simon Goldschmidt
//
// uIP version Copyright (c) 2002-2003, Adam Dunkels.
// All rights reserved.
//
// RFC 1035 - Domain names - implementation and specification
// RFC 2181 - Clarifications to the DNS Specification
//
// @todo: define good default values (rfc compliance)
// @todo: improve answer parsing, more checkings...
// @todo: check RFC1035 - 7.3. Processing responses
// @todo: one-shot mDNS: dual-stack fallback to another IP version
const std = @import("std");
const opt_z = @import("../opt.zig");
const arch_z = @import("../arch.zig");
const err_z = @import("../err.zig");
const def_z = @import("def.zig");
const pbuf_z = @import("pbuf.zig");
const udp_z = @import("udp.zig");
const ip_addr_z = @import("ip_addr.zig");
const ip4_addr_z = @import("ipv4/ip4_addr.zig");
const dns_p = @import("../prot/dns.zig");

const err_t = err_z.err_t;

// DNS timer period
pub const DNS_TMR_INTERVAL = 1000;

// DNS resolve types:
pub const LWIP_DNS_ADDRTYPE_IPV4 = 0;
pub const LWIP_DNS_ADDRTYPE_IPV6 = 1;
pub const LWIP_DNS_ADDRTYPE_IPV4_IPV6 = 2; // try to resolve IPv4 first, try IPv6 if IPv4 fails only
pub const LWIP_DNS_ADDRTYPE_IPV6_IPV4 = 3; // try to resolve IPv6 first, try IPv4 if IPv6 fails only
pub const LWIP_DNS_ADDRTYPE_DEFAULT = LWIP_DNS_ADDRTYPE_IPV4;

pub const dns_mquery_v4group = ip_addr_z.IPADDR4_INIT_BYTES(224, 0, 0, 251);

// Callback which is invoked when a hostname is found.
// A function of this type must be implemented by the application using the DNS resolver.
// @param name pointer to the name that was looked up.
// @param ipaddr pointer to an ip_addr_t containing the IP address of the hostname,
//        or NULL if the name could not be found (or on any other error).
// @param callback_arg a user-specified callback argument passed to dns_gethostbyname
pub const dns_found_callback = *const fn (name: [*:0]const u8, ipaddr: ?*const ip_addr_z.ip_addr_t, callback_arg: ?*anyopaque) void;

// Random generator function to create random TXIDs and source ports for queries
fn DNS_RAND_TXID() u32 {
    return arch_z.LWIP_RAND();
}

// Limits the source port to be >= 1024 by default
fn DNS_PORT_ALLOWED(port: u16) bool {
    return port >= 1024;
}

// DNS maximum number of retries when asking for a name, before "timeout".
const DNS_MAX_RETRIES = 4;

// DNS resource record max. TTL (one week as default)
const DNS_MAX_TTL = 604800;

// The number of parallel requests (i.e. calls to dns_gethostbyname
// that cannot be answered from the DNS table.
// This is set to the table size by default.
const DNS_MAX_REQUESTS = opt_z.DNS_TABLE_SIZE;

// The number of UDP source ports used in parallel
const DNS_MAX_SOURCE_PORTS = DNS_MAX_REQUESTS;

const DNS_SERVER_PORT = 53;

// DNS query message structure.
// No packing needed: only used locally on the stack.
const dns_query = extern struct {
    // DNS query record starts with either a domain name or a pointer
    // to a name already present somewhere in the packet.
    type: u16,
    cls: u16,
};
const SIZEOF_DNS_QUERY = 4;

// DNS answer message structure.
// No packing needed: only used locally on the stack.
const dns_answer = extern struct {
    // DNS answer record starts with either a domain name or a pointer
    // to a name already present somewhere in the packet.
    type: u16,
    cls: u16,
    ttl: u32,
    len: u16,
};
const SIZEOF_DNS_ANSWER = 10;
// maximum allowed size for the struct due to non-packed
const SIZEOF_DNS_ANSWER_ASSERT = 12;

// DNS table entry states
const DNS_STATE_UNUSED = 0;
const DNS_STATE_NEW = 1;
const DNS_STATE_ASKING = 2;
const DNS_STATE_DONE = 3;

// DNS table entry
const dns_table_entry = extern struct {
    ttl: u32,
    ipaddr: ip_addr_z.ip_addr_t,
    txid: u16,
    state: u8,
    server_idx: u8,
    tmr: u8,
    retries: u8,
    seqno: u8,
    pcb_idx: u8,
    name: [opt_z.DNS_MAX_NAME_LENGTH]u8,
};

// DNS request table entry: used when dns_gehostbyname cannot answer the
// request from the DNS table
const dns_req_entry = struct {
    // pointer to callback on DNS query done
    found: ?dns_found_callback,
    // argument passed to the callback function
    arg: ?*anyopaque,
    dns_table_idx: u8,
};

// Globals

// DNS variables
var dns_pcbs: [DNS_MAX_SOURCE_PORTS]?*udp_z.udp_pcb = @splat(null);
var dns_last_pcb_idx: u8 = 0;
var dns_seqno: u8 = 0;
var dns_table: [opt_z.DNS_TABLE_SIZE]dns_table_entry = std.mem.zeroes([opt_z.DNS_TABLE_SIZE]dns_table_entry);
var dns_requests: [DNS_MAX_REQUESTS]dns_req_entry = std.mem.zeroes([DNS_MAX_REQUESTS]dns_req_entry);
var dns_servers: [opt_z.DNS_MAX_SERVERS]ip_addr_z.ip_addr_t = std.mem.zeroes([opt_z.DNS_MAX_SERVERS]ip_addr_z.ip_addr_t);

// Initialize the resolver: set up the UDP pcb and configure the default server
// (if DNS_SERVER_ADDRESS is set).
pub fn dns_init() void {
    arch_z.LWIP_ASSERT("sanity check SIZEOF_DNS_QUERY", @sizeOf(dns_query) == SIZEOF_DNS_QUERY, @src());
    arch_z.LWIP_ASSERT("sanity check SIZEOF_DNS_ANSWER", @sizeOf(dns_answer) <= SIZEOF_DNS_ANSWER_ASSERT, @src());

    // if dns client not yet initialized...
}

// Initialize one of the DNS servers.
//
// @param numdns the index of the DNS server to set must be < DNS_MAX_SERVERS
// @param dnsserver IP address of the DNS server to set
pub fn dns_setserver(numdns: u8, dnsserver: ?*const ip_addr_z.ip_addr_t) void {
    if (numdns < opt_z.DNS_MAX_SERVERS) {
        if (dnsserver != null) {
            dns_servers[numdns] = dnsserver.?.*;
        } else {
            dns_servers[numdns] = ip_addr_z.IP_ADDR_ANY.*;
        }
    }
}

// Obtain one of the currently configured DNS server.
//
// @param numdns the index of the DNS server
// @return IP address of the indexed DNS server or "ip_addr_any" if the DNS
//         server has not been configured.
pub fn dns_getserver(numdns: u8) *const ip_addr_z.ip_addr_t {
    if (numdns < opt_z.DNS_MAX_SERVERS) {
        return &dns_servers[numdns];
    } else {
        return ip_addr_z.IP_ADDR_ANY;
    }
}

// The DNS resolver client timer - handle retries and timeouts and should
// be called every DNS_TMR_INTERVAL milliseconds (every second by default).
pub fn dns_tmr() void {
    dns_check_entries();
}

// Look up a hostname in the array of known hostnames.
//
// @note This function only looks in the internal array of known
// hostnames, it does not send out a query for the hostname if none
// was found. The function dns_enqueue() can be used to send a query
// for a hostname.
//
// @param name the hostname to look up
// @param addr the hostname's IP address, as u32_t (instead of ip_addr_t to
//         better check for failure: != IPADDR_NONE) or IPADDR_NONE if the hostname
//         was not found in the cached dns_table.
// @return ERR_OK if found, ERR_ARG if not found
fn dns_lookup(name: [*]const u8, addr: ?*ip_addr_z.ip_addr_t) err_t {
    // Walk through name list, return entry if found. If not, return NULL.
    var i: u8 = 0;
    while (i < opt_z.DNS_TABLE_SIZE) : (i += 1) {
        if ((dns_table[i].state == DNS_STATE_DONE) and
            (def_z.lwip_strnicmp(name, &dns_table[i].name, dns_table[i].name.len) == 0))
        {
            if (addr != null) {
                ip_addr_z.ip_addr_copy(addr.?, dns_table[i].ipaddr);
            }
            return err_z.ERR_OK;
        }
    }

    return err_z.ERR_ARG;
}

// Compare the "dotted" name "query" with the encoded name "response"
// to make sure an answer from the DNS server matches the current dns_table
// entry (otherwise, answers might arrive late for hostname not on the list
// any more).
//
// @param query hostname (not encoded) from the dns_table
// @param p pbuf containing the encoded hostname in the DNS response
// @param start_offset offset into p where the name starts
// @return 0xFFFF: names differ, other: names equal -> offset behind name
fn dns_compare_name(query_: [*]const u8, p: *const pbuf_z.pbuf, start_offset: u16) u16 {
    var query = query_;
    var n: i32 = undefined;
    var response_offset: u16 = start_offset;

    while (true) {
        n = pbuf_z.pbuf_try_get_at(p, response_offset);
        response_offset +%= 1;
        if (n < 0) {
            return 0xFFFF;
        }
        // @see RFC 1035 - 4.1.4. Message compression
        if ((n & 0xc0) == 0xc0) {
            // Compressed name: cannot be equal since we don't send them
            return 0xFFFF;
        } else {
            // Not compressed name
            while (n > 0) {
                const c = pbuf_z.pbuf_try_get_at(p, response_offset);
                if (c < 0) {
                    return 0xFFFF;
                }
                if (query[0] != @as(u8, @intCast(c))) {
                    return 0xFFFF;
                }
                response_offset += 1;
                query += 1;
                n -= 1;
            }
            query += 1;
        }
        n = pbuf_z.pbuf_try_get_at(p, response_offset);
        if (n < 0) {
            return 0xFFFF;
        }
        if (n == 0) break;
    }

    return response_offset + 1;
}

// Walk through a compact encoded DNS name and return the end of the name.
//
// @param p pbuf containing the name
// @param query_idx start index into p pointing to encoded DNS name in the DNS server response
// @return index to end of the name
fn dns_skip_name(p: *const pbuf_z.pbuf, query_idx: u16) u16 {
    var n: i32 = undefined;
    var offset: u16 = query_idx;

    while (true) {
        n = pbuf_z.pbuf_try_get_at(p, offset);
        offset +%= 1;
        if (n < 0) {
            return 0xFFFF;
        }
        // @see RFC 1035 - 4.1.4. Message compression
        if ((n & 0xc0) == 0xc0) {
            // Compressed name: since we only want to skip it (not check it), stop here
            break;
        } else {
            // Not compressed name
            if (@as(i32, offset) + n >= p.tot_len) {
                return 0xFFFF;
            }
            offset = @intCast(@as(i32, offset) + n);
        }
        n = pbuf_z.pbuf_try_get_at(p, offset);
        if (n < 0) {
            return 0xFFFF;
        }
        if (n == 0) break;
    }

    return offset + 1;
}

// Send a DNS query packet.
//
// @param idx the DNS table entry index for which to send a request
// @return ERR_OK if packet is sent; an err_t indicating the problem otherwise
fn dns_send(idx: u8) err_t {
    var err: err_t = undefined;
    var hdr: dns_p.dns_hdr = undefined;
    var qry: dns_query = undefined;
    var query_idx: u16 = undefined;
    var copy_len: u16 = undefined;
    var n: u8 = undefined;
    var pcb_idx: u8 = undefined;
    const entry = &dns_table[idx];

    arch_z.LWIP_ASSERT("dns server out of array", entry.server_idx < opt_z.DNS_MAX_SERVERS, @src());
    if (ip_addr_z.ip_addr_isany_val(dns_servers[entry.server_idx])) {
        // DNS server not valid anymore, e.g. PPP netif has been shut down
        // call specified callback function if provided
        dns_call_found(idx, null);
        // flush this entry
        entry.state = DNS_STATE_UNUSED;
        return err_z.ERR_OK;
    }

    // if here, we have either a new query or a retry on a previous query to process
    const p = pbuf_z.pbuf_alloc(pbuf_z.PBUF_TRANSPORT, @intCast(dns_p.SIZEOF_DNS_HDR + arch_z.strlen(@ptrCast(&entry.name)) + 2 +
        SIZEOF_DNS_QUERY), pbuf_z.PBUF_RAM);
    if (p != null) {
        var dst: *const ip_addr_z.ip_addr_t = undefined;
        var dst_port: u16 = undefined;
        // fill dns header
        arch_z.memset(&hdr, 0, dns_p.SIZEOF_DNS_HDR);
        hdr.id = def_z.lwip_htons(entry.txid);
        hdr.flags1 = dns_p.DNS_FLAG1_RD;
        hdr.numquestions = def_z.PP_HTONS(1);
        _ = pbuf_z.pbuf_take(p, @ptrCast(&hdr), dns_p.SIZEOF_DNS_HDR);
        var hostname_pos: usize = 0;

        // convert hostname into suitable query format.
        query_idx = dns_p.SIZEOF_DNS_HDR;
        while (true) {
            const hostname_part = hostname_pos;
            n = 0;
            while (entry.name[hostname_pos] != '.' and entry.name[hostname_pos] != 0) : (hostname_pos += 1) {
                n += 1;
            }
            copy_len = @intCast(hostname_pos - hostname_part);
            pbuf_z.pbuf_put_at(p, query_idx, n);
            _ = pbuf_z.pbuf_take_at(p, entry.name[hostname_part..].ptr, copy_len, query_idx + 1);
            query_idx += @as(u16, n) + 1;
            if (entry.name[hostname_pos] == 0) break;
            hostname_pos += 1;
        }
        pbuf_z.pbuf_put_at(p, query_idx, 0);
        query_idx += 1;

        // fill dns query
        qry.type = def_z.PP_HTONS(dns_p.DNS_RRTYPE_A);
        qry.cls = def_z.PP_HTONS(dns_p.DNS_RRCLASS_IN);
        _ = pbuf_z.pbuf_take_at(p, @ptrCast(&qry), SIZEOF_DNS_QUERY, query_idx);

        pcb_idx = entry.pcb_idx;
        // send dns packet
        {
            dst_port = DNS_SERVER_PORT;
            dst = &dns_servers[entry.server_idx];
        }
        err = udp_z.udp_sendto(dns_pcbs[pcb_idx], p.?, dst, dst_port);

        // free pbuf
        _ = pbuf_z.pbuf_free(p);
    } else {
        err = err_z.ERR_MEM;
    }

    return err;
}

fn dns_alloc_random_port() ?*udp_z.udp_pcb {
    var err: err_t = undefined;

    const pcb = udp_z.udp_new_ip_type(ip_addr_z.IPADDR_TYPE_ANY) orelse {
        // out of memory, have to reuse an existing pcb
        return null;
    };
    while (true) {
        const port: u16 = @truncate(DNS_RAND_TXID());
        if (DNS_PORT_ALLOWED(port)) {
            err = udp_z.udp_bind(pcb, ip_addr_z.IP_ANY_TYPE, port);
        } else {
            // this port is not allowed, try again
            err = err_z.ERR_USE;
        }
        if (err != err_z.ERR_USE) break;
    }
    if (err != err_z.ERR_OK) {
        udp_z.udp_remove(pcb);
        return null;
    }
    udp_z.udp_recv(pcb, dns_recv, null);
    return pcb;
}

// dns_alloc_pcb() - allocates a new pcb (or reuses an existing one) to be used
// for sending a request
//
// @return an index into dns_pcbs
fn dns_alloc_pcb() u8 {
    var i: u8 = 0;
    var idx: u8 = undefined;

    while (i < DNS_MAX_SOURCE_PORTS) : (i += 1) {
        if (dns_pcbs[i] == null) {
            break;
        }
    }
    if (i < DNS_MAX_SOURCE_PORTS) {
        dns_pcbs[i] = dns_alloc_random_port();
        if (dns_pcbs[i] != null) {
            // succeeded
            dns_last_pcb_idx = i;
            return i;
        }
    }
    // if we come here, creating a new UDP pcb failed, so we have to use
    // an already existing one
    i = 0;
    idx = dns_last_pcb_idx + 1;
    while (i < DNS_MAX_SOURCE_PORTS) : ({
        i += 1;
        idx += 1;
    }) {
        if (idx >= DNS_MAX_SOURCE_PORTS) {
            idx = 0;
        }
        if (dns_pcbs[idx] != null) {
            dns_last_pcb_idx = idx;
            return idx;
        }
    }
    return DNS_MAX_SOURCE_PORTS;
}

// dns_call_found() - call the found callback and check if there are duplicate
// entries for the given hostname. If there are any, their found callback will
// be called and they will be removed.
//
// @param idx dns table index of the entry that is resolved or removed
// @param addr IP address for the hostname (or NULL on error or memory shortage)
fn dns_call_found(idx: u8, addr: ?*ip_addr_z.ip_addr_t) void {
    var i: u8 = 0;
    while (i < DNS_MAX_REQUESTS) : (i += 1) {
        if (dns_requests[i].found != null and (dns_requests[i].dns_table_idx == idx)) {
            (dns_requests[i].found.?)(@ptrCast(&dns_table[idx].name), addr, dns_requests[i].arg);
            // flush this entry
            dns_requests[i].found = null;
        }
    }
    // close the pcb used unless other request are using it
    i = 0;
    while (i < DNS_MAX_REQUESTS) : (i += 1) {
        if (i == idx) {
            continue; // only check other requests
        }
        if (dns_table[i].state == DNS_STATE_ASKING) {
            if (dns_table[i].pcb_idx == dns_table[idx].pcb_idx) {
                // another request is still using the same pcb
                dns_table[idx].pcb_idx = DNS_MAX_SOURCE_PORTS;
                break;
            }
        }
    }
    if (dns_table[idx].pcb_idx < DNS_MAX_SOURCE_PORTS) {
        // if we come here, the pcb is not used any more and can be removed
        udp_z.udp_remove(dns_pcbs[dns_table[idx].pcb_idx].?);
        dns_pcbs[dns_table[idx].pcb_idx] = null;
        dns_table[idx].pcb_idx = DNS_MAX_SOURCE_PORTS;
    }
}

// Create a query transmission ID that is unique for all outstanding queries
fn dns_create_txid() u16 {
    var txid: u16 = undefined;

    again: while (true) {
        txid = @truncate(DNS_RAND_TXID());

        // check whether the ID is unique
        var i: u8 = 0;
        while (i < opt_z.DNS_TABLE_SIZE) : (i += 1) {
            if ((dns_table[i].state == DNS_STATE_ASKING) and
                (dns_table[i].txid == txid))
            {
                // ID already used by another pending query
                continue :again;
            }
        }

        return txid;
    }
}

// dns_check_entry() - see if entry has not yet been queried and, if so, sends out a query.
// Check an entry in the dns_table:
// - send out query for new entries
// - retry old pending entries on timeout (also with different servers)
// - remove completed entries from the table if their TTL has expired
//
// @param i index of the dns_table entry to check
fn dns_check_entry(i: u8) void {
    var err: err_t = undefined;
    const entry = &dns_table[i];

    arch_z.LWIP_ASSERT("array index out of bounds", i < opt_z.DNS_TABLE_SIZE, @src());

    switch (entry.state) {
        DNS_STATE_NEW => {
            // initialize new entry
            entry.txid = dns_create_txid();
            entry.state = DNS_STATE_ASKING;
            entry.server_idx = 0;
            entry.tmr = 1;
            entry.retries = 0;

            // send DNS packet for this entry
            err = dns_send(i);
            if (err != err_z.ERR_OK) {}
        },
        DNS_STATE_ASKING => {
            entry.tmr -%= 1;
            if (entry.tmr == 0) {
                entry.retries += 1;
                if (entry.retries == DNS_MAX_RETRIES) {
                    if ((entry.server_idx + 1 < opt_z.DNS_MAX_SERVERS) and !ip_addr_z.ip_addr_isany_val(dns_servers[entry.server_idx + 1])) {
                        // change of server
                        entry.server_idx += 1;
                        entry.tmr = 1;
                        entry.retries = 0;
                    } else {
                        // call specified callback function if provided
                        dns_call_found(i, null);
                        // flush this entry
                        entry.state = DNS_STATE_UNUSED;
                        return;
                    }
                } else {
                    // wait longer for the next retry
                    entry.tmr = entry.retries;
                }

                // send DNS packet for this entry
                err = dns_send(i);
                if (err != err_z.ERR_OK) {}
            }
        },
        DNS_STATE_DONE => {
            // if the time to live is nul
            if (entry.ttl == 0) {
                // flush this entry, there cannot be any related pending entries in this state
                entry.state = DNS_STATE_UNUSED;
            } else {
                entry.ttl -= 1;
                if (entry.ttl == 0) {
                    entry.state = DNS_STATE_UNUSED;
                }
            }
        },
        DNS_STATE_UNUSED => {
            // nothing to do
        },
        else => {
            arch_z.LWIP_ASSERT("unknown dns_table entry state:", false, @src());
        },
    }
}

// Call dns_check_entry for each entry in dns_table - check all entries.
fn dns_check_entries() void {
    var i: u8 = 0;
    while (i < opt_z.DNS_TABLE_SIZE) : (i += 1) {
        dns_check_entry(i);
    }
}

// Save TTL and call dns_call_found for correct response.
fn dns_correct_response(idx: u8, ttl: u32) void {
    const entry = &dns_table[idx];

    entry.state = DNS_STATE_DONE;

    // read the answer resource record's TTL, and maximize it if needed
    entry.ttl = ttl;
    if (entry.ttl > DNS_MAX_TTL) {
        entry.ttl = DNS_MAX_TTL;
    }
    dns_call_found(idx, &entry.ipaddr);

    if (entry.ttl == 0) {
        // RFC 883, page 29: "Zero values are
        // interpreted to mean that the RR can only be used for the
        // transaction in progress, and should not be cached."
        // -> flush this entry now
        // entry reused during callback?
        if (entry.state == DNS_STATE_DONE) {
            entry.state = DNS_STATE_UNUSED;
        }
    }
}

// Receive input function for DNS response packets arriving for the dns UDP pcb.
fn dns_recv(arg: ?*anyopaque, pcb: *udp_z.udp_pcb, p: *pbuf_z.pbuf, addr: *const ip_addr_z.ip_addr_t, port: u16) void {
    var i: u8 = undefined;
    var txid: u16 = undefined;
    var res_idx: u16 = undefined;
    var hdr: dns_p.dns_hdr = undefined;
    var ans: dns_answer = undefined;
    var qry: dns_query = undefined;
    var nquestions: u16 = undefined;
    var nanswers: u16 = undefined;

    _ = arg;
    _ = pcb;
    _ = port;

    memerr: {
        // is the dns message big enough ?
        if (p.tot_len < (dns_p.SIZEOF_DNS_HDR + SIZEOF_DNS_QUERY)) {
            // free pbuf and return
            break :memerr;
        }

        // copy dns payload inside static buffer for processing
        if (pbuf_z.pbuf_copy_partial(p, @ptrCast(&hdr), dns_p.SIZEOF_DNS_HDR, 0) == dns_p.SIZEOF_DNS_HDR) {
            // Match the ID in the DNS header with the name table.
            txid = def_z.lwip_htons(hdr.id);
            i = 0;
            while (i < opt_z.DNS_TABLE_SIZE) : (i += 1) {
                const entry = &dns_table[i];
                if ((entry.state == DNS_STATE_ASKING) and
                    (entry.txid == txid))
                {
                    // We only care about the question(s) and the answers. The authrr
                    // and the extrarr are simply discarded.
                    nquestions = def_z.lwip_htons(hdr.numquestions);
                    nanswers = def_z.lwip_htons(hdr.numanswers);

                    // Check for correct response.
                    if ((hdr.flags1 & dns_p.DNS_FLAG1_RESPONSE) == 0) {
                        break :memerr; // ignore this packet
                    }
                    if (nquestions != 1) {
                        break :memerr; // ignore this packet
                    }

                    {
                        // Check whether response comes from the same network address to which the
                        // question was sent. (RFC 5452)
                        if (!ip_addr_z.ip_addr_cmp(addr, &dns_servers[entry.server_idx])) {
                            break :memerr; // ignore this packet
                        }
                    }

                    // Check if the name in the "question" part match with the name in the entry and
                    // skip it if equal.
                    res_idx = dns_compare_name(&entry.name, p, dns_p.SIZEOF_DNS_HDR);
                    if (res_idx == 0xFFFF) {
                        break :memerr; // ignore this packet
                    }

                    // check if "question" part matches the request
                    if (pbuf_z.pbuf_copy_partial(p, @ptrCast(&qry), SIZEOF_DNS_QUERY, res_idx) != SIZEOF_DNS_QUERY) {
                        break :memerr; // ignore this packet
                    }
                    if ((qry.cls != def_z.PP_HTONS(dns_p.DNS_RRCLASS_IN)) or
                        (qry.type != def_z.PP_HTONS(dns_p.DNS_RRTYPE_A)))
                    {
                        break :memerr; // ignore this packet
                    }
                    // skip the rest of the "question" part
                    res_idx += SIZEOF_DNS_QUERY;

                    // Check for error. If so, call callback to inform.
                    if ((hdr.flags2 & dns_p.DNS_FLAG2_ERR_MASK) != 0) {} else {
                        while ((nanswers > 0) and (res_idx < p.tot_len)) {
                            // skip answer resource record's host name
                            res_idx = dns_skip_name(p, res_idx);
                            if (res_idx == 0xFFFF) {
                                break :memerr; // ignore this packet
                            }

                            // Check for IP address type and Internet class. Others are discarded.
                            if (pbuf_z.pbuf_copy_partial(p, @ptrCast(&ans), SIZEOF_DNS_ANSWER, res_idx) != SIZEOF_DNS_ANSWER) {
                                break :memerr; // ignore this packet
                            }
                            res_idx += SIZEOF_DNS_ANSWER;

                            if (ans.cls == def_z.PP_HTONS(dns_p.DNS_RRCLASS_IN)) {
                                if ((ans.type == def_z.PP_HTONS(dns_p.DNS_RRTYPE_A)) and (ans.len == def_z.PP_HTONS(@sizeOf(ip4_addr_z.ip4_addr_t)))) {
                                    {
                                        var ip4addr: ip4_addr_z.ip4_addr_t = undefined;
                                        // read the IP address after answer resource record's header
                                        if (pbuf_z.pbuf_copy_partial(p, @ptrCast(&ip4addr), @sizeOf(ip4_addr_z.ip4_addr_t), res_idx) != @sizeOf(ip4_addr_z.ip4_addr_t)) {
                                            break :memerr; // ignore this packet
                                        }
                                        ip_addr_z.ip_addr_copy_from_ip4(&dns_table[i].ipaddr, ip4addr);
                                        _ = pbuf_z.pbuf_free(p);
                                        // handle correct response
                                        dns_correct_response(i, def_z.lwip_ntohl(ans.ttl));
                                        return;
                                    }
                                }
                            }
                            // skip this answer
                            if (@as(i32, res_idx) + def_z.lwip_htons(ans.len) > 0xFFFF) {
                                break :memerr; // ignore this packet
                            }
                            res_idx += def_z.lwip_htons(ans.len);
                            nanswers -= 1;
                        }
                    }
                    // call callback to indicate error, clean up memory and return
                    _ = pbuf_z.pbuf_free(p);
                    dns_call_found(i, null);
                    dns_table[i].state = DNS_STATE_UNUSED;
                    return;
                }
            }
        }
    }

    // memerr:
    // deallocate memory and return
    _ = pbuf_z.pbuf_free(p);
    return;
}

// Queues a new hostname to resolve and sends out a DNS query for that hostname
//
// @param name the hostname that is to be queried
// @param hostnamelen length of the hostname
// @param found a callback function to be called on success, failure or timeout
// @param callback_arg argument to pass to the callback function
// @return err_t return code.
fn dns_enqueue(name: [*]const u8, hostnamelen: usize, found: ?dns_found_callback, callback_arg: ?*anyopaque) err_t {
    var i: u8 = undefined;
    var lseq: u8 = undefined;
    var lseqi: u8 = undefined;
    var entry: *dns_table_entry = undefined;
    var namelen: usize = undefined;
    var req: ?*dns_req_entry = undefined;

    var r: u8 = undefined;
    // check for duplicate entries
    i = 0;
    while (i < opt_z.DNS_TABLE_SIZE) : (i += 1) {
        if ((dns_table[i].state == DNS_STATE_ASKING) and
            (def_z.lwip_strnicmp(name, &dns_table[i].name, dns_table[i].name.len) == 0))
        {
            // this is a duplicate entry, find a free request entry
            r = 0;
            while (r < DNS_MAX_REQUESTS) : (r += 1) {
                if (dns_requests[r].found == null) {
                    dns_requests[r].found = found;
                    dns_requests[r].arg = callback_arg;
                    dns_requests[r].dns_table_idx = i;
                    return err_z.ERR_INPROGRESS;
                }
            }
        }
    }
    // no duplicate entries found

    // search an unused entry, or the oldest one
    lseq = 0;
    lseqi = opt_z.DNS_TABLE_SIZE;
    i = 0;
    while (i < opt_z.DNS_TABLE_SIZE) : (i += 1) {
        entry = &dns_table[i];
        // is it an unused entry ?
        if (entry.state == DNS_STATE_UNUSED) {
            break;
        }
        // check if this is the oldest completed entry
        if (entry.state == DNS_STATE_DONE) {
            const age: u8 = dns_seqno -% entry.seqno;
            if (age > lseq) {
                lseq = age;
                lseqi = i;
            }
        }
    }

    // if we don't have found an unused entry, use the oldest completed one
    if (i == opt_z.DNS_TABLE_SIZE) {
        if ((lseqi >= opt_z.DNS_TABLE_SIZE) or (dns_table[lseqi].state != DNS_STATE_DONE)) {
            // no entry can be used now, table is full
            return err_z.ERR_MEM;
        } else {
            // use the oldest completed one
            i = lseqi;
            entry = &dns_table[i];
        }
    }

    // find a free request entry
    req = null;
    r = 0;
    while (r < DNS_MAX_REQUESTS) : (r += 1) {
        if (dns_requests[r].found == null) {
            req = &dns_requests[r];
            break;
        }
    }
    if (req == null) {
        // no request entry can be used now, table is full
        return err_z.ERR_MEM;
    }
    req.?.dns_table_idx = i;

    // use this entry

    // fill the entry
    entry.state = DNS_STATE_NEW;
    entry.seqno = dns_seqno;
    req.?.found = found;
    req.?.arg = callback_arg;
    namelen = @min(hostnamelen, opt_z.DNS_MAX_NAME_LENGTH - 1);
    arch_z.MEMCPY(&entry.name, name, namelen);
    entry.name[namelen] = 0;

    entry.pcb_idx = dns_alloc_pcb();
    if (entry.pcb_idx >= DNS_MAX_SOURCE_PORTS) {
        // failed to get a UDP pcb
        entry.state = DNS_STATE_UNUSED;
        req.?.found = null;
        return err_z.ERR_MEM;
    }

    dns_seqno +%= 1;

    // force to send query without waiting timer
    dns_check_entry(i);

    // dns query is enqueued
    return err_z.ERR_INPROGRESS;
}

// Resolve a hostname (string) into an IP address.
// NON-BLOCKING callback version for use with raw API!!!
//
// Returns immediately with one of err_t return codes:
// - ERR_OK if hostname is a valid IP address string or the host
//   name is already in the local names table.
// - ERR_INPROGRESS enqueue a request to be sent to the DNS server
//   for resolution if no errors are present.
// - ERR_ARG: dns client not initialized or invalid hostname
//
// @param hostname the hostname that is to be queried
// @param addr pointer to a ip_addr_t where to store the address if it is already
//             cached in the dns_table (only valid if ERR_OK is returned!)
// @param found a callback function to be called on success, failure or timeout (only if
//              ERR_INPROGRESS is returned!)
// @param callback_arg argument to pass to the callback function
// @return a err_t return code.
pub fn dns_gethostbyname(hostname: ?[*:0]const u8, addr: ?*ip_addr_z.ip_addr_t, found: ?dns_found_callback, callback_arg: ?*anyopaque) err_t {
    return dns_gethostbyname_addrtype(hostname, addr, found, callback_arg, LWIP_DNS_ADDRTYPE_DEFAULT);
}

// Like dns_gethostbyname, but returned address type can be controlled:
// @param hostname the hostname that is to be queried
// @param addr pointer to a ip_addr_t where to store the address if it is already
//             cached in the dns_table (only valid if ERR_OK is returned!)
// @param found a callback function to be called on success, failure or timeout (only if
//              ERR_INPROGRESS is returned!)
// @param callback_arg argument to pass to the callback function
// @param dns_addrtype - LWIP_DNS_ADDRTYPE_IPV4_IPV6: try to resolve IPv4 first, try IPv6 if IPv4 fails only
//                     - LWIP_DNS_ADDRTYPE_IPV6_IPV4: try to resolve IPv6 first, try IPv4 if IPv6 fails only
//                     - LWIP_DNS_ADDRTYPE_IPV4: try to resolve IPv4 only
//                     - LWIP_DNS_ADDRTYPE_IPV6: try to resolve IPv6 only
pub fn dns_gethostbyname_addrtype(hostname: ?[*:0]const u8, addr: ?*ip_addr_z.ip_addr_t, found: ?dns_found_callback, callback_arg: ?*anyopaque, dns_addrtype: u8) err_t {
    var hostnamelen: usize = undefined;
    // not initialized or no valid server yet, or invalid addr pointer
    // or invalid hostname or invalid hostname length
    if ((addr == null) or
        (hostname == null) or (hostname.?[0] == 0))
    {
        return err_z.ERR_ARG;
    }
    hostnamelen = arch_z.strlen(hostname.?);
    if (hostnamelen >= opt_z.DNS_MAX_NAME_LENGTH) {
        return err_z.ERR_ARG;
    }

    if (arch_z.strcmp(hostname.?, "localhost") == 0) {
        ip_addr_z.ip_addr_set_loopback(false, addr.?);
        return err_z.ERR_OK;
    }

    // host name already in octet notation? set ip addr and return ERR_OK
    if (ip_addr_z.ipaddr_aton(hostname.?, addr)) {
        return err_z.ERR_OK;
    }
    // already have this address cached?
    if (dns_lookup(hostname.?, addr) == err_z.ERR_OK) {
        return err_z.ERR_OK;
    }
    _ = dns_addrtype;

    {
        // prevent calling found callback if no server is set, return error instead
        if (ip_addr_z.ip_addr_isany_val(dns_servers[0])) {
            return err_z.ERR_VAL;
        }
    }

    // queue query with specified callback
    return dns_enqueue(hostname.?, hostnamelen, found, callback_arg);
}
