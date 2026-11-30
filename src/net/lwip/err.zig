// lwIP Error codes

pub const err_t = i8;

// Definitions for error constants.
// No error, everything OK.
pub const ERR_OK: err_t = 0;
// Out of memory error.
pub const ERR_MEM: err_t = -1;
// Buffer error.
pub const ERR_BUF: err_t = -2;
// Timeout.
pub const ERR_TIMEOUT: err_t = -3;
// Routing problem.
pub const ERR_RTE: err_t = -4;
// Operation in progress
pub const ERR_INPROGRESS: err_t = -5;
// Illegal value.
pub const ERR_VAL: err_t = -6;
// Operation would block.
pub const ERR_WOULDBLOCK: err_t = -7;
// Address in use.
pub const ERR_USE: err_t = -8;
// Already connecting.
pub const ERR_ALREADY: err_t = -9;
// Conn already established.
pub const ERR_ISCONN: err_t = -10;
// Not connected.
pub const ERR_CONN: err_t = -11;
// Low-level netif error
pub const ERR_IF: err_t = -12;

// Connection aborted.
pub const ERR_ABRT: err_t = -13;
// Connection reset.
pub const ERR_RST: err_t = -14;
// Connection closed.
pub const ERR_CLSD: err_t = -15;
// Illegal argument.
pub const ERR_ARG: err_t = -16;

pub fn ERR_IS_FATAL(e: err_t) bool {
    return e <= ERR_ABRT;
}
