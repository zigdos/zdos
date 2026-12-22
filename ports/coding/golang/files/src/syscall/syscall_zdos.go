// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package syscall

import (
	"internal/goarch"
	"internal/runtime/zdos"
	"sync"
	"unsafe"
)

// This package looks like a Unix one, so that os, net and internal/poll
// use Go's code for Unix; file names are ZDOS's (C:\DIR\FILE, / works too).
//
// A descriptor is a ZDOS handle + 3: 0, 1 and 2 are the standard streams,
// which have no handle.

const (
	Stdin  = 0
	Stdout = 1
	Stderr = 2

	firstFD = 3
	maxFDs  = 1024
)

const (
	O_RDONLY  = 0
	O_WRONLY  = 1
	O_RDWR    = 2
	O_ACCMODE = 3

	O_CREAT     = 0100
	O_EXCL      = 0200
	O_NOFOLLOW  = 0400
	O_TRUNC     = 01000
	O_APPEND    = 02000
	O_NONBLOCK  = 04000
	O_SYNC      = 010000
	O_DIRECTORY = 020000
	O_CLOEXEC   = 0

	F_DUPFD = 0
	F_GETFD = 1
	F_SETFD = 2
	F_GETFL = 3
	F_SETFL = 4

	F_DUPFD_CLOEXEC = 0
)

const ImplementsGetwd = true

// zdoscall is runtime.syscall_zdoscall.
func zdoscall(fn uintptr, args *[8]uintptr) (r, rHigh uintptr, err uint32)

// call calls one of ZDOS's functions (internal/runtime/zdos). Pointers are
// converted to uintptr in its argument list: uintptrescapes keeps them.
//
//go:uintptrescapes
//go:noinline
func call(fn uintptr, a ...uintptr) (uintptr, Errno) {
	var args [8]uintptr
	copy(args[:], a)
	r, _, e := zdoscall(fn, &args)
	return r, Errno(e)
}

// call64 is call for the functions with a 64-bit result.
//
//go:uintptrescapes
//go:noinline
func call64(fn uintptr, a ...uintptr) (int64, Errno) {
	var args [8]uintptr
	copy(args[:], a)
	r, high, e := zdoscall(fn, &args)
	if goarch.PtrSize == 4 {
		return int64(uint64(r) | uint64(high)<<32), Errno(e)
	}
	return int64(r), Errno(e)
}

func failure(e Errno) error {
	if e == 0 {
		return EIO
	}
	return e
}

// done is the result of a function that returns a bool.
func done(r uintptr, e Errno) error {
	if uint8(r) != 0 {
		return nil
	}
	return failure(e)
}

// count is the result of one that returns a count, or -1.
func count(n int64, e Errno) (int, error) {
	if n < 0 {
		return -1, failure(e)
	}
	return int(n), nil
}

var none byte

func buf(b []byte) unsafe.Pointer {
	if len(b) == 0 {
		return unsafe.Pointer(&none)
	}
	return unsafe.Pointer(&b[0])
}

// DESCRIPTORS

type descriptor struct {
	mu     sync.Mutex
	kind   uint8
	flags  int    // O_ACCMODE, O_APPEND, O_NONBLOCK
	path   string // of a directory or a file
	offset int64  // of a file
	lock   int    // a directory's, see Flock
}

const (
	closed = iota
	file
	directory
	pipe
	socket
	console // /dev/tty
	serial  // COM1 ..., /dev/ttyS0 ...
)

var descriptors [maxFDs]descriptor

func handleOf(fd int) uintptr { return uintptr(int32(fd - firstFD)) }

func descriptorOf(fd int) *descriptor {
	if fd < firstFD || fd-firstFD >= maxFDs {
		return nil
	}
	d := &descriptors[fd-firstFD]
	if d.kind == closed {
		return nil
	}
	return d
}

func newFD(handle uintptr, kind uint8, flags int, path string) (int, error) {
	h := int(int32(handle))
	if h >= maxFDs {
		call(zdos.FilesApi.Close, handle)
		return -1, EMFILE
	}
	d := &descriptors[h]
	d.mu.Lock()
	d.flags, d.path, d.offset = flags, path, 0
	d.kind = kind
	d.mu.Unlock()
	return h + firstFD, nil
}

func Close(fd int) error {
	d := descriptorOf(fd)
	if d == nil {
		if fd >= 0 && fd < firstFD {
			return nil
		}
		return EBADF
	}
	d.kind = closed
	if d.lock != 0 {
		l := d.lock
		d.lock = 0
		Close(l)
	}
	call(zdos.FilesApi.Close, handleOf(fd))
	return nil
}

func CloseOnExec(fd int) {} // programs start with the streams given only

func SetNonblock(fd int, nonblocking bool) error {
	d := descriptorOf(fd)
	if d == nil {
		if fd == Stdin {
			stdinNonblock = nonblocking
			return nil
		}
		if fd >= 0 && fd < firstFD {
			return nil
		}
		return EBADF
	}
	if d.kind == socket {
		v := uintptr(0)
		if nonblocking {
			v = 1
		}
		if err := done(call(zdos.NetApi.SetOption, handleOf(fd), soNonblocking, v)); err != nil {
			return err
		}
	}
	if nonblocking {
		d.flags |= O_NONBLOCK
	} else {
		d.flags &^= O_NONBLOCK
	}
	return nil
}

// FdFlags is fcntl's F_GETFL, for internal/syscall/unix.
func FdFlags(fd int) (int, error) {
	if d := descriptorOf(fd); d != nil {
		return d.flags, nil
	}
	if fd >= 0 && fd < firstFD {
		return O_RDWR, nil
	}
	return 0, EBADF
}

func Dup(fd int) (int, error) {
	d := descriptorOf(fd)
	if d == nil {
		return -1, EBADF
	}
	r, e := call(zdos.FilesApi.Dup, handleOf(fd))
	if int32(r) < 0 {
		return -1, failure(e)
	}
	n, err := newFD(r, d.kind, d.flags, d.path)
	if err == nil {
		descriptors[n-firstFD].offset = d.offset
	}
	return n, err
}

// FILES

const (
	openRead   = 0
	openWrite  = 1
	openUpdate = 2
)

// deviceName is a name for what ZDOS calls /dev/...
func deviceName(path string) string {
	if len(path) > 4 && path[:4] == `\\.\` && isPort(path[4:]) {
		return path[4:]
	}
	if len(path) == 3 && (path[0]|32) == 'n' && (path[1]|32) == 'u' && (path[2]|32) == 'l' {
		return "/dev/null"
	}
	return path
}

// What new files and folders don't give others
const umask = 022

// isPort tells COM ports: COM1 ... COM9 (also \\.\COM1), /dev/ttyS0 ...,
// /dev/ttyUSB0 ..., /dev/ttyACM0 ...
func isPort(path string) bool {
	n := len(path)
	if n == 5 && path[4] == ':' {
		n--
	}
	if n == 4 && path[0]|32 == 'c' && path[1]|32 == 'o' && path[2]|32 == 'm' {
		return '1' <= path[3] && path[3] <= '9'
	}
	for _, p := range [...]string{"/dev/ttyS", "/dev/ttyUSB", "/dev/ttyACM"} {
		if n == len(p)+1 && path[:n-1] == p {
			return '0' <= path[n-1] && path[n-1] <= '9'
		}
	}
	return false
}

func Open(path string, mode int, perm uint32) (int, error) {
	path = deviceName(path)
	defer cwdUse(path)()
	write := mode&O_ACCMODE != O_RDONLY
	port := isPort(path)
	device := port || len(path) > 5 && path[:5] == "/dev/"
	var st statEx
	err := statPath(path, &st)
	exists := err == nil
	zmode := uintptr(openUpdate) // makes a missing file
	switch {
	case port:
	case device:
		if !write {
			zmode = openRead
		}
	case exists:
		if mode&O_CREAT != 0 && mode&O_EXCL != 0 {
			return -1, EEXIST
		}
		if st.isDir {
			if write {
				return -1, EISDIR
			}
			return openDir(path)
		}
		if mode&O_DIRECTORY != 0 {
			return -1, ENOTDIR
		}
		if !write {
			zmode = openRead
		} else if mode&O_TRUNC != 0 {
			zmode = openWrite
		}
	case mode&O_CREAT == 0 || err != error(ENOENT):
		return -1, err
	}
	r, e := call(zdos.FilesApi.Open, uintptr(unsafe.Pointer(unsafe.StringData(path))), uintptr(len(path)), zmode)
	if int32(r) < 0 {
		return -1, failure(e)
	}
	if !exists && !device {
		// New files get the mode asked for, where files have one
		mode := perm & 0777 &^ umask
		if statPath(path, &st) == nil && st.hasMode() && st.mode&0777 != mode {
			done(call(zdos.FilesApi.SetMode, uintptr(unsafe.Pointer(unsafe.StringData(path))), uintptr(len(path)), uintptr(mode)))
		}
	}
	kind := uint8(file)
	if device {
		kind = pipe // no position
		if path == "/dev/tty" {
			kind = console
		} else if port {
			kind = serial
		}
	}
	return newFD(r, kind, mode&(O_ACCMODE|O_APPEND), fullPath(path))
}

func openDir(path string) (int, error) {
	r, e := call(zdos.FilesApi.OpenDir, uintptr(unsafe.Pointer(unsafe.StringData(path))), uintptr(len(path)))
	if int32(r) < 0 {
		return -1, failure(e)
	}
	return newFD(r, directory, O_RDONLY, fullPath(path))
}

func seekHandle(fd int, pos int64) error {
	if goarch.PtrSize == 4 {
		return done(call(zdos.FilesApi.Seek, handleOf(fd), uintptr(pos), uintptr(uint64(pos)>>32)))
	}
	return done(call(zdos.FilesApi.Seek, handleOf(fd), uintptr(pos)))
}

func readHandle(fd int, p []byte) (int, error) {
	return count(call64(zdos.FilesApi.Read, handleOf(fd), uintptr(buf(p)), uintptr(len(p))))
}

func writeHandle(fd int, p []byte) (int, error) {
	return count(call64(zdos.FilesApi.Write, handleOf(fd), uintptr(buf(p)), uintptr(len(p))))
}

func sizeHandle(fd int) (int64, error) {
	n, e := call64(zdos.FilesApi.Size, handleOf(fd))
	if n < 0 {
		return -1, failure(e)
	}
	return n, nil
}

const (
	pollIn  = 1
	pollOut = 4
)

type pollFD struct {
	handle          int32
	events, revents uint16
}

func ready(fd int, events uint16) bool {
	p := pollFD{handle: int32(fd - firstFD), events: events}
	r, _ := call(zdos.FilesApi.Poll, uintptr(unsafe.Pointer(&p)), 1, 0)
	return int32(r) != 0
}

func Read(fd int, p []byte) (int, error) {
	if fd == Stdin {
		return readStdin(p)
	}
	d := descriptorOf(fd)
	if d == nil {
		return -1, EBADF // the console's output can't be read
	}
	switch d.kind {
	case file:
		if d.flags&O_ACCMODE == O_WRONLY {
			return -1, EBADF
		}
		d.mu.Lock()
		defer d.mu.Unlock()
		n, err := preadLocked(fd, p, d.offset)
		if n > 0 {
			d.offset += int64(n)
		}
		return n, err
	case directory:
		return -1, EISDIR
	case console:
		return readConsole(p, d.flags&O_NONBLOCK != 0)
	}
	if d.kind == serial {
		if d.flags&O_NONBLOCK != 0 {
			var c serialConfig
			if serialCall(fd, serialGet, &c) == 0 && c.received == 0 {
				return -1, EAGAIN
			}
		}
		return readHandle(fd, p)
	}
	if d.kind == pipe && d.flags&O_NONBLOCK != 0 && !ready(fd, pollIn) {
		return -1, EAGAIN
	}
	return readHandle(fd, p)
}

func Write(fd int, p []byte) (int, error) {
	if fd == Stdout || fd == Stderr {
		fn := zdos.ConsoleApi.Print
		if fd == Stderr {
			fn = zdos.ConsoleApi.PrintError
		}
		if len(p) > 0 {
			call(fn, uintptr(buf(p)), uintptr(len(p)))
		}
		return len(p), nil
	}
	d := descriptorOf(fd)
	if d == nil {
		return -1, EBADF
	}
	switch d.kind {
	case file:
		if d.flags&O_ACCMODE == O_RDONLY {
			return -1, EBADF
		}
		d.mu.Lock()
		defer d.mu.Unlock()
		if d.flags&O_APPEND != 0 {
			end, err := sizeHandle(fd)
			if err != nil {
				return -1, err
			}
			d.offset = end
		}
		n, err := pwriteLocked(fd, p, d.offset)
		if n > 0 {
			d.offset += int64(n)
		}
		return n, err
	case directory:
		return -1, EISDIR
	case socket:
		return Sendto1(fd, p, nil)
	case console, serial:
		return writeHandle(fd, p)
	}
	if d.flags&O_NONBLOCK != 0 && !ready(fd, pollOut) {
		return -1, EAGAIN
	}
	return writeHandle(fd, p)
}

func preadLocked(fd int, p []byte, offset int64) (int, error) {
	if err := seekHandle(fd, offset); err != nil {
		return -1, err
	}
	return readHandle(fd, p)
}

func pwriteLocked(fd int, p []byte, offset int64) (int, error) {
	if err := seekHandle(fd, offset); err != nil {
		return -1, err
	}
	n, err := writeHandle(fd, p)
	if n > 0 && maps.any.Load() {
		maps.written(descriptorOf(fd).path, p[:n], offset)
	}
	return n, err
}

func Pread(fd int, p []byte, offset int64) (int, error) {
	d := descriptorOf(fd)
	if d == nil || d.kind != file {
		return -1, EBADF
	}
	if offset < 0 {
		return -1, EINVAL
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	return preadLocked(fd, p, offset)
}

func Pwrite(fd int, p []byte, offset int64) (int, error) {
	d := descriptorOf(fd)
	if d == nil || d.kind != file {
		return -1, EBADF
	}
	if offset < 0 {
		return -1, EINVAL
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	return pwriteLocked(fd, p, offset)
}

func Seek(fd int, offset int64, whence int) (int64, error) {
	d := descriptorOf(fd)
	if d == nil {
		return -1, EBADF
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.kind == directory && offset == 0 && whence == 0 {
		// From its start again: a new handle in the place of the old
		r, e := call(zdos.FilesApi.OpenDir, uintptr(unsafe.Pointer(unsafe.StringData(d.path))), uintptr(len(d.path)))
		if int32(r) < 0 {
			return -1, failure(e)
		}
		d.offset = int64(int32(r)) + 1
		return 0, nil
	}
	if d.kind != file {
		return -1, EINVAL
	}
	switch whence {
	case 1:
		offset += d.offset
	case 2:
		end, err := sizeHandle(fd)
		if err != nil {
			return -1, err
		}
		offset += end
	}
	if offset < 0 {
		return -1, EINVAL
	}
	d.offset = offset
	return offset, nil
}

func Ftruncate(fd int, length int64) error {
	if descriptorOf(fd) == nil {
		return EBADF
	}
	if length < 0 {
		return EINVAL
	}
	if goarch.PtrSize == 4 {
		return done(call(zdos.FilesApi.SetSize, handleOf(fd), uintptr(length), uintptr(uint64(length)>>32)))
	}
	return done(call(zdos.FilesApi.SetSize, handleOf(fd), uintptr(length)))
}

func Truncate(path string, length int64) error {
	fd, err := Open(path, O_RDWR, 0)
	if err != nil {
		return err
	}
	defer Close(fd)
	return Ftruncate(fd, length)
}

func Fsync(fd int) error {
	d := descriptorOf(fd)
	if d == nil {
		return EBADF
	}
	if d.kind != file || d.flags&O_ACCMODE == O_RDONLY {
		return nil
	}
	return done(call(zdos.FilesApi.Commit, handleOf(fd)))
}

func Pipe(p []int) error {
	if len(p) != 2 {
		return EINVAL
	}
	var h [2]int32
	if err := done(call(zdos.FilesApi.Pipe, uintptr(unsafe.Pointer(&h)))); err != nil {
		return err
	}
	var err error
	if p[0], err = newFD(uintptr(h[0]), pipe, O_RDONLY, ""); err != nil {
		call(zdos.FilesApi.Close, uintptr(h[1]))
		return err
	}
	if p[1], err = newFD(uintptr(h[1]), pipe, O_WRONLY, ""); err != nil {
		Close(p[0])
	}
	return err
}

// Flock takes a lock of the whole file (how: 1 shared, 2 exclusive; 4:
// don't wait), or lets it go (8), as flock(2).
//
// Directories have no locks: a file in the folder for temporary files,
// named after the directory, is locked for one.
func Flock(fd int, how int) error {
	d := descriptorOf(fd)
	if d == nil {
		return EBADF
	}
	if d.kind == directory {
		d.mu.Lock()
		defer d.mu.Unlock()
		if d.lock == 0 {
			if how&8 != 0 {
				return nil
			}
			l, err := Open(`C:\TEMP\LOCK`+hex(nameHash(d.path)), O_RDWR|O_CREAT, 0666)
			if err != nil {
				return err
			}
			d.lock = l
		}
		return Flock(d.lock, how)
	}
	h := handleOf(fd)
	if how&8 != 0 {
		return done(call(zdos.FilesApi.Unlock, h, 0, 0, 0, 0))
	}
	exclusive, wait := uintptr(0), ^uintptr(0)
	if how&2 != 0 {
		exclusive = 1
	}
	if how&4 != 0 {
		wait = 0
	}
	if goarch.PtrSize == 4 {
		return done(call(zdos.FilesApi.Lock, h, 0, 0, 0, 0, exclusive, wait))
	}
	return done(call(zdos.FilesApi.Lock, h, 0, 0, exclusive, wait))
}

const (
	LOCK_SH = 1
	LOCK_EX = 2
	LOCK_NB = 4
	LOCK_UN = 8
)

// STAT

type zTime struct {
	year                                  uint16
	month, day, hour, minute, second, pad uint8
}

type statEx struct {
	size, valid, flags, attrs, mode, uid, gid, links, drive uint32
	isDir                                                   bool
	_                                                       [3]uint8
	fileSize, ino, blocks                                   uint64
	modified, accessed, created, changed                    zTime
}

func (st *statEx) hasMode() bool { return st.valid&1 != 0 }

type Stat_t struct {
	Dev     uint64
	Ino     uint64
	Mode    uint32
	Nlink   uint32
	Uid     uint32
	Gid     uint32
	Rdev    uint64
	Size    int64
	Blksize int64
	Blocks  int64
	Atim    Timespec
	Mtim    Timespec
	Ctim    Timespec
	Btim    Timespec
	Attrs   uint32 // FILE_ATTRIBUTE_...
}

// Stat_t.Attrs
const (
	FILE_ATTRIBUTE_READONLY = 0x01
	FILE_ATTRIBUTE_HIDDEN   = 0x02
	FILE_ATTRIBUTE_SYSTEM   = 0x04
	FILE_ATTRIBUTE_ARCHIVE  = 0x20
)

func (t *zTime) timespec() Timespec {
	if t.year == 0 {
		return Timespec{}
	}
	y, m := int64(t.year), int64(t.month)
	if m <= 2 {
		y--
		m += 12
	}
	days := 365*y + y/4 - y/100 + y/400 + (153*(m-3)+2)/5 + int64(t.day) - 1 - 719468
	return Timespec{Sec: days*86400 + int64(t.hour)*3600 + int64(t.minute)*60 + int64(t.second)}
}

func zTimeOf(sec int64) zTime {
	days, rest := sec/86400, sec%86400
	if rest < 0 {
		days--
		rest += 86400
	}
	z := days + 719468
	era := z / 146097
	doe := z - era*146097
	yoe := (doe - doe/1460 + doe/36524 - doe/146096) / 365
	doy := doe - (365*yoe + yoe/4 - yoe/100)
	mp := (5*doy + 2) / 153
	m := mp + 3
	y := yoe + era*400
	if m > 12 {
		m -= 12
		y++
	}
	return zTime{year: uint16(y), month: uint8(m), day: uint8(doy - (153*mp+2)/5 + 1),
		hour: uint8(rest / 3600), minute: uint8(rest / 60 % 60), second: uint8(rest % 60)}
}

func statPath(path string, st *statEx) error {
	*st = statEx{size: uint32(unsafe.Sizeof(*st))}
	return done(call(zdos.FilesApi.StatEx, uintptr(unsafe.Pointer(unsafe.StringData(path))), uintptr(len(path)), uintptr(unsafe.Pointer(st))))
}

func (out *Stat_t) fill(st *statEx, path string) {
	*out = Stat_t{
		Dev: uint64(st.drive), Ino: st.ino, Mode: st.mode, Nlink: max(st.links, 1),
		Uid: st.uid, Gid: st.gid, Size: int64(st.fileSize), Blksize: 4096, Blocks: int64(st.blocks),
		Atim: st.accessed.timespec(), Mtim: st.modified.timespec(), Ctim: st.changed.timespec(),
		Btim: st.created.timespec(), Attrs: st.attrs,
	}
	if st.valid&0x10 == 0 {
		out.Blocks = (out.Size + 511) / 512
	}
	if st.accessed.year == 0 {
		out.Atim = out.Mtim
	}
	if st.changed.year == 0 {
		out.Ctim = out.Mtim
	}
	if st.valid&8 == 0 && path != "" {
		out.Ino = nameHash(path) // FAT has no file numbers
	}
}

// nameHash is a number for a path: FNV-1a of it in capitals.
func nameHash(path string) uint64 {
	h := uint64(14695981039346656037)
	for i := 0; i < len(path); i++ {
		c := path[i]
		if 'a' <= c && c <= 'z' {
			c -= 32
		}
		h = (h ^ uint64(c)) * 1099511628211
	}
	return h
}

func hex(n uint64) string {
	var b [16]byte
	for i := range b {
		b[i] = "0123456789ABCDEF"[n>>(60-4*i)&15]
	}
	return string(b[:])
}

func Stat(path string, out *Stat_t) error {
	path = deviceName(path)
	if path == "/dev/null" {
		*out = Stat_t{Mode: S_IFCHR | 0666, Nlink: 1}
		return nil
	}
	defer cwdUse(path)()
	var st statEx
	if err := statPath(path, &st); err != nil {
		return err
	}
	out.fill(&st, fullPath(path))
	return nil
}

func Lstat(path string, out *Stat_t) error { return Stat(path, out) }

func Fstat(fd int, out *Stat_t) error {
	if fd >= 0 && fd < firstFD {
		*out = Stat_t{Mode: S_IFCHR | 0620, Nlink: 1}
		if redirected(fd) {
			out.Mode = S_IFIFO | 0600
		}
		return nil
	}
	d := descriptorOf(fd)
	if d == nil {
		return EBADF
	}
	switch d.kind {
	case directory:
		return Stat(d.path, out)
	case socket:
		*out = Stat_t{Mode: S_IFSOCK | 0600, Nlink: 1}
		return nil
	case console, serial:
		*out = Stat_t{Mode: S_IFCHR | 0666, Nlink: 1}
		return nil
	case pipe:
		*out = Stat_t{Mode: S_IFIFO | 0600, Nlink: 1}
		if d.path != "" {
			out.Mode = S_IFCHR | 0666
		}
		return nil
	}
	st := statEx{size: uint32(unsafe.Sizeof(statEx{}))}
	if err := done(call(zdos.FilesApi.FstatEx, handleOf(fd), uintptr(unsafe.Pointer(&st)))); err != nil {
		return err
	}
	out.fill(&st, d.path)
	return nil
}

func redirected(fd int) bool {
	fn := zdos.ConsoleApi.InputRedirected
	switch fd {
	case Stdout:
		fn = zdos.ConsoleApi.OutputRedirected
	case Stderr:
		fn = zdos.ConsoleApi.ErrorRedirected
	}
	r, _ := call(fn)
	return uint8(r) != 0
}

// FOLDERS

// ReadDirEntry gives the next entry of a directory and what Stat tells
// about it; "" at the end.
func ReadDirEntry(fd int, out *Stat_t) (string, error) {
	d := descriptorOf(fd)
	if d == nil {
		return "", EBADF
	}
	if d.kind != directory {
		return "", ENOTDIR
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	h := handleOf(fd)
	if d.offset > 0 {
		h = uintptr(d.offset - 1) // after Seek
	}
	var name [1024]byte
	for {
		st := statEx{size: uint32(unsafe.Sizeof(statEx{}))}
		n, e := call(zdos.FilesApi.ReadDirEx, h, uintptr(unsafe.Pointer(&st)), uintptr(unsafe.Pointer(&name)), uintptr(len(name)))
		if n == 0 {
			if d.offset > 0 {
				call(zdos.FilesApi.Close, h)
				d.offset = 0
			}
			if e != 0 {
				return "", e
			}
			return "", nil
		}
		s := string(name[:n])
		if s == "." || s == ".." {
			continue
		}
		path := d.path
		if len(path) > 0 && path[len(path)-1] != '\\' {
			path += `\`
		}
		out.fill(&st, path+s)
		return s, nil
	}
}

func Mkdir(path string, perm uint32) error {
	defer cwdUse(path)()
	if err := done(call(zdos.FilesApi.MakeDir, uintptr(unsafe.Pointer(unsafe.StringData(path))), uintptr(len(path)))); err != nil {
		return err
	}
	if perm&0777&^umask != 0755 {
		done(call(zdos.FilesApi.SetMode, uintptr(unsafe.Pointer(unsafe.StringData(path))), uintptr(len(path)), uintptr(perm&07777&^umask)))
	}
	return nil
}

func remove(path string, dir bool) error {
	defer cwdUse(path)()
	var st statEx
	if err := statPath(path, &st); err != nil {
		return err
	}
	if st.isDir != dir {
		if dir {
			return ENOTDIR
		}
		return EISDIR
	}
	fn := zdos.FilesApi.DeleteFile
	if dir {
		// Only delete_tree deletes folders
		fd, err := openDir(path)
		if err != nil {
			return err
		}
		name, err := ReadDirEntry(fd, new(Stat_t))
		Close(fd)
		if err != nil {
			return err
		}
		if name != "" {
			return ENOTEMPTY
		}
		fn = zdos.FilesApi.DeleteTree
	}
	return done(call(fn, uintptr(unsafe.Pointer(unsafe.StringData(path))), uintptr(len(path))))
}

func Unlink(path string) error { return remove(path, false) }
func Rmdir(path string) error  { return remove(path, true) }

func Rename(from, to string) error {
	defer cwdUse(from)()
	var a, b statEx
	if err := statPath(from, &a); err != nil {
		return err
	}
	if fullPath(from) != fullPath(to) && statPath(to, &b) == nil && !sameName(fullPath(from), fullPath(to)) {
		// move doesn't replace, rename does:
		if b.isDir {
			return EEXIST
		}
		if a.isDir {
			return ENOTDIR
		}
		if err := done(call(zdos.FilesApi.DeleteFile, uintptr(unsafe.Pointer(unsafe.StringData(to))), uintptr(len(to)))); err != nil {
			return err
		}
	}
	return done(call(zdos.FilesApi.Move, uintptr(unsafe.Pointer(unsafe.StringData(from))), uintptr(len(from)),
		uintptr(unsafe.Pointer(unsafe.StringData(to))), uintptr(len(to))))
}

func sameName(a, b string) bool {
	if len(a) != len(b) {
		return false
	}
	for i := 0; i < len(a); i++ {
		x, y := a[i], b[i]
		if 'a' <= x && x <= 'z' {
			x -= 32
		}
		if 'a' <= y && y <= 'z' {
			y -= 32
		}
		if x != y {
			return false
		}
	}
	return true
}

func Link(path, link string) error                      { return ENOTSUP }
func Symlink(path, link string) error                   { return ENOTSUP }
func Readlink(path string, b []byte) (n int, err error) { return -1, EINVAL }
func Umask(mask int) int                                { return umask }
func Lchown(path string, uid, gid int) error            { return Chown(path, uid, gid) }

func Chmod(path string, mode uint32) error {
	defer cwdUse(path)()
	return done(call(zdos.FilesApi.SetMode, uintptr(unsafe.Pointer(unsafe.StringData(path))), uintptr(len(path)), uintptr(mode&07777)))
}

func Fchmod(fd int, mode uint32) error {
	d := descriptorOf(fd)
	if d == nil || d.path == "" {
		return EBADF
	}
	return Chmod(d.path, mode)
}

func Chown(path string, uid, gid int) error {
	defer cwdUse(path)()
	return done(call(zdos.FilesApi.SetOwner, uintptr(unsafe.Pointer(unsafe.StringData(path))), uintptr(len(path)), uintptr(uint32(uid)), uintptr(uint32(gid))))
}

func Fchown(fd int, uid, gid int) error {
	d := descriptorOf(fd)
	if d == nil || d.path == "" {
		return EBADF
	}
	return Chown(d.path, uid, gid)
}

// UTIME_OMIT as a time's Nsec leaves it as it is.
const UTIME_OMIT = -0x2

func UtimesNano(path string, ts []Timespec) error {
	if len(ts) != 2 {
		return EINVAL
	}
	if ts[1].Nsec == UTIME_OMIT {
		return nil // ZDOS sets the time of the last change only
	}
	defer cwdUse(path)()
	t := zTimeOf(int64(ts[1].Sec))
	return done(call(zdos.FilesApi.SetTime, uintptr(unsafe.Pointer(unsafe.StringData(path))), uintptr(len(path)), uintptr(unsafe.Pointer(&t))))
}

// THE CURRENT FOLDER

// The program has one, and a new program starts in it: cwdLock is held
// while StartProcess has another for that, and by those that use it.
var cwdLock sync.RWMutex

func cwdUse(path string) func() {
	if len(path) > 2 && path[1] == ':' && (path[2] == '\\' || path[2] == '/') {
		return func() {}
	}
	cwdLock.RLock()
	return cwdLock.RUnlock
}

func getcwd() (string, error) {
	var b [1024]byte
	n, e := call(zdos.FilesApi.GetCwd, uintptr(unsafe.Pointer(&b)), uintptr(len(b)))
	if n == 0 || n > uintptr(len(b)) {
		return "", failure(e)
	}
	return string(b[:n]), nil
}

func chdir(path string) error {
	return done(call(zdos.FilesApi.SetCwd, uintptr(unsafe.Pointer(unsafe.StringData(path))), uintptr(len(path))))
}

func Getwd() (string, error) {
	cwdLock.RLock()
	defer cwdLock.RUnlock()
	return getcwd()
}

func Chdir(path string) error {
	cwdLock.Lock()
	defer cwdLock.Unlock()
	return chdir(path)
}

func Fchdir(fd int) error {
	d := descriptorOf(fd)
	if d == nil {
		return EBADF
	}
	if d.kind != directory {
		return ENOTDIR
	}
	return Chdir(d.path)
}

func fullPath(path string) string {
	var b [1024]byte
	n, _ := call(zdos.FilesApi.FullPath, uintptr(unsafe.Pointer(unsafe.StringData(path))), uintptr(len(path)), uintptr(unsafe.Pointer(&b)), uintptr(len(b)))
	if n == 0 || n > uintptr(len(b)) {
		return path
	}
	return string(b[:n])
}

// FullPath is path from the root, with its drive.
func FullPath(path string) (string, error) {
	if path == "" {
		return "", ENOENT
	}
	defer cwdUse(path)()
	return fullPath(path), nil
}

// TIME

type Timespec struct {
	Sec  int64
	Nsec int64
}

type Timeval struct {
	Sec  int64
	Usec int64
}

func setTimespec(sec, nsec int64) Timespec { return Timespec{Sec: sec, Nsec: nsec} }
func setTimeval(sec, usec int64) Timeval   { return Timeval{Sec: sec, Usec: usec} }

func Gettimeofday(tv *Timeval) error {
	var t zTime
	call(zdos.TimeApi.Get, uintptr(unsafe.Pointer(&t)))
	*tv = Timeval{Sec: t.timespec().Sec}
	return nil
}

// USERS

type ids struct {
	real, uid, saved, gid, count uint32
	groups                       [16]uint32
}

func getIDs() (i ids) {
	call(zdos.ProgramsApi.GetIds, uintptr(unsafe.Pointer(&i)))
	return
}

func Getuid() int  { i := getIDs(); return int(i.real) }
func Geteuid() int { i := getIDs(); return int(i.uid) }
func Getgid() int  { i := getIDs(); return int(i.gid) }
func Getegid() int { return Getgid() }

func Getgroups() ([]int, error) {
	i := getIDs()
	var g []int
	for _, x := range i.groups[:min(i.count, 16)] {
		g = append(g, int(x))
	}
	return g, nil
}

// Getprogname is the running program's path.
func Getprogname() (string, error) {
	var b [1024]byte
	n, e := call(zdos.ProgramsApi.ProgramPath, uintptr(unsafe.Pointer(&b)), uintptr(len(b)))
	if n == 0 || n > uintptr(len(b)) {
		return "", failure(e)
	}
	return string(b[:n]), nil
}

type Rlimit struct {
	Cur uint64
	Max uint64
}

const RLIMIT_NOFILE = 0

func Getrlimit(which int, lim *Rlimit) error { return ENOSYS }

// Sendfile is for callers outside: os and net don't use it.
func Sendfile(outfd int, infd int, offset *int64, count int) (written int, err error) {
	return 0, ENOSYS
}

// RandomGet fills b with random bytes fit for keys.
func RandomGet(b []byte) error {
	if len(b) == 0 {
		return nil
	}
	return done(call(zdos.SystemApi.Random, uintptr(buf(b)), uintptr(len(b))))
}
