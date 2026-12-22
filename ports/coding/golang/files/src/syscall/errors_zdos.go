// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package syscall

import (
	"errors"
	"internal/oserror"
	"internal/strconv"
)

// An Errno is a ZDOS error code (last_error), or one of those after them
// that this package gives itself.
type Errno uintptr

const (
	ENOENT        Errno = 1
	ENOPATH       Errno = 2 // the folder isn't there
	EEXIST        Errno = 3
	EACCES        Errno = 4
	EROFS         Errno = 5
	ENOSPC        Errno = 6
	EMFILE        Errno = 7
	EBADF         Errno = 8
	ENOMEM        Errno = 9
	EBADNAME      Errno = 10
	EIO           Errno = 11
	ENOTSUP       Errno = 12
	ENOTDIR       Errno = 13
	EISDIR        Errno = 14
	ENOTEMPTY     Errno = 15
	EINVAL        Errno = 16
	EINTR         Errno = 17
	ETIMEDOUT     Errno = 18
	EAGAIN        Errno = 19
	EPIPE         Errno = 20
	ECHILD        Errno = 21
	ENETDOWN      Errno = 22
	EINPROGRESS   Errno = 23
	EALREADY      Errno = 24
	EADDRINUSE    Errno = 25
	EHOSTUNREACH  Errno = 26
	EISCONN       Errno = 27
	ENOTCONN      Errno = 28
	ECONNREFUSED  Errno = 29
	ECONNRESET    Errno = 30
	ECONNABORTED  Errno = 31
	EMSGSIZE      Errno = 32
	EHOSTNOTFOUND Errno = 33
	ENOTSOCK      Errno = 34
	ENAMETOOLONG  Errno = 35

	EPERM Errno = iota + 65 // 100
	ENOSYS
	ESRCH
	E2BIG
	EAFNOSUPPORT
	EPROTONOSUPPORT
	ENOPROTOOPT
	EADDRNOTAVAIL
	ENFILE
	ENOBUFS
	EXDEV
	ELOOP
	ENXIO
	EFAULT
	EPROTOTYPE
	ENETUNREACH
	ERANGE
	EBUSY
	ENOTTY
	ENODEV
	EBADFD
	EDEADLK
	ENOLCK
	EILSEQ
	ESPIPE
	ESTALE
	EDQUOT
	EFBIG
	EMLINK
	ENOEXEC
	ETXTBSY
	EOVERFLOW
	ECANCELED
	EDOM
	ENODATA
	EPROTO
	EDESTADDRREQ
	ENETRESET
	EHOSTDOWN
	ESHUTDOWN
	ETIME
	EPFNOSUPPORT
	ESOCKTNOSUPPORT
	ENOTBLK
	ETOOMANYREFS
	EBADMSG
	EREMOTE
	EUSERS
	EIDRM
	ENOMSG

	EWOULDBLOCK = EAGAIN
	EOPNOTSUPP  = ENOTSUP
)

var errorstr = map[Errno]string{
	ENOENT:          "file not found",
	ENOPATH:         "path not found",
	EEXIST:          "file exists",
	EACCES:          "access denied",
	EROFS:           "disk is write-protected",
	ENOSPC:          "disk full",
	EMFILE:          "too many open files",
	EBADF:           "bad file descriptor",
	ENOMEM:          "out of memory",
	EBADNAME:        "invalid file name",
	EIO:             "device error",
	ENOTSUP:         "not supported",
	ENOTDIR:         "not a directory",
	EISDIR:          "is a directory",
	ENOTEMPTY:       "directory not empty",
	EINVAL:          "invalid argument",
	EINTR:           "interrupted",
	ETIMEDOUT:       "timed out",
	EAGAIN:          "resource temporarily unavailable",
	EPIPE:           "broken pipe",
	ECHILD:          "no child processes",
	ENETDOWN:        "network is down",
	EINPROGRESS:     "operation now in progress",
	EALREADY:        "operation already in progress",
	EADDRINUSE:      "address already in use",
	EHOSTUNREACH:    "no route to host",
	EISCONN:         "already connected",
	ENOTCONN:        "not connected",
	ECONNREFUSED:    "connection refused",
	ECONNRESET:      "connection reset by peer",
	ECONNABORTED:    "connection aborted",
	EMSGSIZE:        "message too long",
	EHOSTNOTFOUND:   "host not found",
	ENOTSOCK:        "not a socket",
	ENAMETOOLONG:    "file name too long",
	EPERM:           "operation not permitted",
	ENOSYS:          "function not implemented",
	ESRCH:           "no such process",
	E2BIG:           "argument list too long",
	EAFNOSUPPORT:    "address family not supported",
	EPROTONOSUPPORT: "protocol not supported",
	ENOPROTOOPT:     "protocol not available",
	EADDRNOTAVAIL:   "cannot assign requested address",
	ENFILE:          "too many open files in system",
	ENOBUFS:         "no buffer space available",
	EXDEV:           "not the same drive",
	ELOOP:           "too many levels of symbolic links",
	ENXIO:           "no such device or address",
	EFAULT:          "bad address",
	EPROTOTYPE:      "protocol wrong type for socket",
	ENETUNREACH:     "network is unreachable",
	ERANGE:          "result too large",
	EBUSY:           "device or resource busy",
	ENOTTY:          "not a terminal",
	ENODEV:          "no such device",
	EBADFD:          "file descriptor in bad state",
	EDEADLK:         "resource deadlock avoided",
	ENOLCK:          "no locks available",
	EILSEQ:          "invalid byte sequence",
	ESPIPE:          "illegal seek",
	ESTALE:          "stale file handle",
	EDQUOT:          "disk quota exceeded",
	EFBIG:           "file too large",
	EMLINK:          "too many links",
	ENOEXEC:         "not a program",
	ETXTBSY:         "text file busy",
	EOVERFLOW:       "value too large",
	ECANCELED:       "operation canceled",
	EDOM:            "argument out of domain",
	ENODATA:         "no data available",
	EPROTO:          "protocol error",
	EDESTADDRREQ:    "destination address required",
	ENETRESET:       "connection dropped by the network",
	EHOSTDOWN:       "host is down",
	ESHUTDOWN:       "sent after shutdown",
	ETIME:           "timer expired",
	EPFNOSUPPORT:    "protocol family not supported",
	ESOCKTNOSUPPORT: "socket type not supported",
	ENOTBLK:         "block device required",
	ETOOMANYREFS:    "too many references",
	EBADMSG:         "bad message",
	EREMOTE:         "object is remote",
	EUSERS:          "too many users",
	EIDRM:           "identifier removed",
	ENOMSG:          "no message",
}

func (e Errno) Error() string {
	if s := errorstr[e]; s != "" {
		return s
	}
	return "errno " + strconv.Itoa(int(e))
}

func (e Errno) Is(target error) bool {
	switch target {
	case oserror.ErrPermission:
		return e == EACCES || e == EPERM || e == EROFS
	case oserror.ErrExist:
		return e == EEXIST || e == ENOTEMPTY
	case oserror.ErrNotExist:
		return e == ENOENT || e == ENOPATH
	case errors.ErrUnsupported:
		return e == ENOSYS || e == ENOTSUP
	}
	return false
}

func (e Errno) Temporary() bool {
	return e == EINTR || e == EMFILE || e == ENFILE || e == ECONNRESET || e == ECONNABORTED || e.Timeout()
}

func (e Errno) Timeout() bool {
	return e == EAGAIN || e == ETIMEDOUT
}
