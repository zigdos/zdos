// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

//go:build zdos && go1.21

// Package unix on ZDOS looks like Linux's, as far as ZDOS has the like:
// terminals, locks, mapped files, polling. names_zdos.go has the rest.
package unix

import (
	"syscall"
	"time"
	"unsafe"
)

func ioctlPtr(fd int, req uint, arg unsafe.Pointer) error {
	_, _, e := syscall.Syscall(syscall.SYS_IOCTL, uintptr(fd), uintptr(req), uintptr(arg))
	if e != 0 {
		return e
	}
	return nil
}

func IoctlGetTermios(fd int, req uint) (*Termios, error) {
	t := new(Termios)
	return t, ioctlPtr(fd, req, unsafe.Pointer(t))
}

func IoctlSetTermios(fd int, req uint, value *Termios) error {
	return ioctlPtr(fd, req, unsafe.Pointer(value))
}

func IoctlGetWinsize(fd int, req uint) (*Winsize, error) {
	w := new(Winsize)
	return w, ioctlPtr(fd, req, unsafe.Pointer(w))
}

func IoctlSetWinsize(fd int, req uint, value *Winsize) error {
	return ioctlPtr(fd, req, unsafe.Pointer(value))
}

func IoctlGetInt(fd int, req uint) (int, error) {
	var v int32
	err := ioctlPtr(fd, req, unsafe.Pointer(&v))
	return int(v), err
}

func IoctlSetInt(fd int, req uint, value int) error {
	_, _, e := syscall.Syscall(syscall.SYS_IOCTL, uintptr(fd), uintptr(req), uintptr(value))
	if e != 0 {
		return e
	}
	return nil
}

func IoctlSetPointerInt(fd int, req uint, value int) error {
	v := int32(value)
	return ioctlPtr(fd, req, unsafe.Pointer(&v))
}

func IoctlRetInt(fd int, req uint) (int, error) { return IoctlGetInt(fd, req) }

const (
	TCSANOW = TCSETS

	F_DUPFD_CLOEXEC = 0x406

	TIOCGETA = TCGETS // BSD's names
	TIOCSETA = TCSETS

	AT_FDCWD            = -0x64
	AT_SYMLINK_NOFOLLOW = 0x100
	AT_REMOVEDIR        = 0x200

	SizeofSockaddrInet4 = 0x10
	IPPROTO_ICMPV6      = 0x3a

	CLOCK_REALTIME  = 0
	CLOCK_MONOTONIC = 1
)

type (
	Time_t int64
)

// FcntlInt is fcntl with a number: the descriptor's flags.
func FcntlInt(fd uintptr, cmd, arg int) (int, error) {
	switch cmd {
	case F_GETFL:
		return syscall.FdFlags(int(fd))
	case F_SETFL:
		return 0, syscall.SetNonblock(int(fd), arg&O_NONBLOCK != 0)
	case F_GETFD, F_SETFD:
		return 0, nil
	case F_DUPFD, F_DUPFD_CLOEXEC:
		return syscall.Dup(int(fd))
	}
	return -1, EINVAL
}

type Utsname struct {
	Sysname, Nodename, Release, Version, Machine, Domainname [65]byte
}

func Uname(u *Utsname) error {
	copy(u.Sysname[:], "ZDOS")
	copy(u.Nodename[:], "zdos")
	copy(u.Machine[:], machine)
	return nil
}

func Send(s int, buf []byte, flags int) error { return syscall.Sendto(s, buf, flags, nil) }

func Getrandom(buf []byte, flags int) (n int, err error) {
	return len(buf), syscall.RandomGet(buf)
}

var start = time.Now()

func ClockGettime(clockid int32, t *Timespec) error {
	if clockid == CLOCK_MONOTONIC {
		*t = NsecToTimespec(int64(time.Since(start)) + 1)
	} else {
		*t = NsecToTimespec(time.Now().UnixNano())
	}
	return nil
}

func Nanosleep(t, leftover *Timespec) error {
	time.Sleep(time.Duration(t.Nano()))
	return nil
}

// Openat and the like: for the current folder, and for paths from the root
func at(dirfd int, path string) error {
	if dirfd == AT_FDCWD || len(path) > 2 && path[1] == ':' {
		return nil
	}
	return ENOTSUP
}

func Openat(dirfd int, path string, flags int, mode uint32) (fd int, err error) {
	if err := at(dirfd, path); err != nil {
		return -1, err
	}
	return syscall.Open(path, flags, mode)
}

func Fstatat(dirfd int, path string, st *Stat_t, flags int) error {
	if err := at(dirfd, path); err != nil {
		return err
	}
	return syscall.Stat(path, st)
}

func Mkdirat(dirfd int, path string, mode uint32) error {
	if err := at(dirfd, path); err != nil {
		return err
	}
	return syscall.Mkdir(path, mode)
}

func Unlinkat(dirfd int, path string, flags int) error {
	if err := at(dirfd, path); err != nil {
		return err
	}
	if flags&AT_REMOVEDIR != 0 {
		return syscall.Rmdir(path)
	}
	return syscall.Unlink(path)
}

func Renameat(olddirfd int, from string, newdirfd int, to string) error {
	if err := at(olddirfd, from); err != nil {
		return err
	}
	return syscall.Rename(from, to)
}

func UtimesNanoAt(dirfd int, path string, ts []Timespec, flags int) error {
	if err := at(dirfd, path); err != nil {
		return err
	}
	return syscall.UtimesNano(path, ts)
}

func Faccessat(dirfd int, path string, mode uint32, flags int) error {
	if err := at(dirfd, path); err != nil {
		return err
	}
	return syscall.Access(path, mode)
}

func ByteSliceToString(s []byte) string {
	for i, c := range s {
		if c == 0 {
			return string(s[:i])
		}
	}
	return string(s)
}

func BytePtrToString(p *byte) string {
	if p == nil {
		return ""
	}
	n := 0
	for ; *(*byte)(unsafe.Add(unsafe.Pointer(p), n)) != 0; n++ {
	}
	return string(unsafe.Slice(p, n))
}

func BytePtrFromString(s string) (*byte, error)    { return syscall.BytePtrFromString(s) }
func ByteSliceFromString(s string) ([]byte, error) { return syscall.ByteSliceFromString(s) }

func Readv(fd int, iovs [][]byte) (n int, err error) {
	for _, b := range iovs {
		c, err := syscall.Read(fd, b)
		if err != nil {
			if n > 0 {
				return n, nil
			}
			return c, err
		}
		n += c
		if c < len(b) {
			break
		}
	}
	return n, nil
}

func Writev(fd int, iovs [][]byte) (n int, err error) {
	for _, b := range iovs {
		if len(b) == 0 {
			continue
		}
		c, err := syscall.Write(fd, b)
		if err != nil {
			if n > 0 {
				return n, nil
			}
			return c, err
		}
		n += c
		if c < len(b) {
			break
		}
	}
	return n, nil
}

func ErrnoName(e syscall.Errno) string { return e.Error() }

func SignalName(s syscall.Signal) string { return s.String() }

func SignalNum(s string) syscall.Signal {
	for i := syscall.Signal(1); i < 32; i++ {
		if i.String() == s {
			return i
		}
	}
	return 0
}

// MmapPtr and MunmapPtr are Mmap's for an address, which ZDOS can't choose.
func MunmapPtr(addr unsafe.Pointer, length uintptr) (err error) {
	return syscall.Munmap(unsafe.Slice((*byte)(addr), length))
}

func MmapPtr(fd int, offset int64, addr unsafe.Pointer, length uintptr, prot int, flags int) (ret unsafe.Pointer, err error) {
	b, err := syscall.Mmap(fd, offset, int(length), prot, flags)
	if err != nil {
		return nil, err
	}
	return unsafe.Pointer(&b[0]), nil
}

// The same locks: ZDOS's are the open file's, as these
const (
	F_OFD_GETLK  = F_GETLK
	F_OFD_SETLK  = F_SETLK
	F_OFD_SETLKW = F_SETLKW

	FADV_NORMAL     = 0
	FADV_RANDOM     = 1
	FADV_SEQUENTIAL = 2
	FADV_WILLNEED   = 3
	FADV_DONTNEED   = 4
)

func Fadvise(fd int, offset int64, length int64, advice int) error { return nil }

func BindToDevice(fd int, device string) error { return ENOPROTOOPT }

func Major(dev uint64) uint32          { return uint32(dev >> 8) }
func Minor(dev uint64) uint32          { return uint32(dev & 0xff) }
func Mkdev(major, minor uint32) uint64 { return uint64(major)<<8 | uint64(minor) }

func Lutimes(path string, tv []Timeval) error { return syscall.Utimes(path, tv) }
func Futimes(fd int, tv []Timeval) error      { return ENOSYS }

// There are no extended attributes.
func Getxattr(path string, attr string, dest []byte) (sz int, err error)  { return -1, ENOTSUP }
func Lgetxattr(path string, attr string, dest []byte) (sz int, err error) { return -1, ENOTSUP }
func Fgetxattr(fd int, attr string, dest []byte) (sz int, err error)      { return -1, ENOTSUP }
func Setxattr(path string, attr string, data []byte, flags int) error     { return ENOTSUP }
func Lsetxattr(path string, attr string, data []byte, flags int) error    { return ENOTSUP }
func Fsetxattr(fd int, attr string, data []byte, flags int) error         { return ENOTSUP }
func Listxattr(path string, dest []byte) (sz int, err error)              { return 0, nil }
func Llistxattr(path string, dest []byte) (sz int, err error)             { return 0, nil }
func Flistxattr(fd int, dest []byte) (sz int, err error)                  { return 0, nil }
func Removexattr(path string, attr string) error                          { return ENOTSUP }
func Lremovexattr(path string, attr string) error                         { return ENOTSUP }

func Fchmodat(dirfd int, path string, mode uint32, flags int) error {
	if err := at(dirfd, path); err != nil {
		return err
	}
	return syscall.Chmod(path, mode)
}

func Fchownat(dirfd int, path string, uid int, gid int, flags int) error {
	if err := at(dirfd, path); err != nil {
		return err
	}
	return syscall.Chown(path, uid, gid)
}

func Mknodat(dirfd int, path string, mode uint32, dev int) error       { return ENOTSUP }
func Readlinkat(dirfd int, path string, buf []byte) (n int, err error) { return -1, EINVAL }
func Unmount(target string, flags int) error                           { return ENOTSUP }

const (
	SEEK_DATA = 3
	SEEK_HOLE = 4

	SYS_UTIMENSAT = 280
)

func CopyFileRange(rfd int, roff *int64, wfd int, woff *int64, len int, flags int) (n int, err error) {
	return 0, ENOSYS
}
