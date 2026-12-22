// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package syscall

import (
	"internal/goarch"
	"internal/runtime/zdos"
	"sync"
	"sync/atomic"
	"unsafe"
)

// What programs for Linux use beyond files and sockets, with Linux's
// names and values: terminals, locks, mapped files, polling. Package
// golang.org/x/sys/unix has it from here (GOROOT/lib/zdosmod).

// TERMINALS

type Termios struct {
	Iflag  uint32
	Oflag  uint32
	Cflag  uint32
	Lflag  uint32
	Line   uint8
	Cc     [32]uint8
	_      [3]byte
	Ispeed uint32
	Ospeed uint32
}

type Winsize struct {
	Row    uint16
	Col    uint16
	Xpixel uint16
	Ypixel uint16
}

const (
	SYS_READ          = 0
	SYS_WRITE         = 1
	SYS_CLOSE         = 3
	SYS_MMAP          = 9
	SYS_MPROTECT      = 10
	SYS_MUNMAP        = 11
	SYS_IOCTL         = 16
	SYS_READV         = 19
	SYS_WRITEV        = 20
	SYS_MSYNC         = 26
	SYS_MADVISE       = 28
	SYS_GETPID        = 39
	SYS_FCNTL         = 72
	SYS_FLOCK         = 73
	SYS_GETTID        = 186
	SYS_FUTEX         = 202
	SYS_FADVISE64     = 221
	SYS_EPOLL_WAIT    = 232
	SYS_EPOLL_CTL     = 233
	SYS_EPOLL_PWAIT   = 281
	SYS_EVENTFD2      = 290
	SYS_EPOLL_CREATE1 = 291
	SYS_GETRANDOM     = 318

	TCGETS     = 0x5401
	TCSETS     = 0x5402
	TCSETSW    = 0x5403
	TCSETSF    = 0x5404
	TCGETS2    = 0x802C542A // the same here
	TCSETS2    = 0x402C542B
	TIOCGPGRP  = 0x540F
	TIOCSPGRP  = 0x5410
	TIOCGWINSZ = 0x5413
	TIOCSWINSZ = 0x5414
	FIONREAD   = 0x541B
	TIOCINQ    = FIONREAD
	TIOCSCTTY  = 0x540E
	TIOCNOTTY  = 0x5422

	IGNBRK   = 0x1
	BRKINT   = 0x2
	IGNPAR   = 0x4
	PARMRK   = 0x8
	INPCK    = 0x10
	ISTRIP   = 0x20
	INLCR    = 0x40
	IGNCR    = 0x80
	ICRNL    = 0x100
	IUCLC    = 0x200
	IXON     = 0x400
	IXANY    = 0x800
	IXOFF    = 0x1000
	IUTF8    = 0x4000
	OPOST    = 0x1
	ONLCR    = 0x4
	CSIZE    = 0x30
	CS8      = 0x30
	CSTOPB   = 0x40
	CREAD    = 0x80
	PARENB   = 0x100
	CLOCAL   = 0x800
	B0       = 0
	B50      = 0x1
	B75      = 0x2
	B110     = 0x3
	B134     = 0x4
	B150     = 0x5
	B200     = 0x6
	B300     = 0x7
	B600     = 0x8
	B1200    = 0x9
	B1800    = 0xa
	B2400    = 0xb
	B4800    = 0xc
	B9600    = 0xd
	B19200   = 0xe
	B38400   = 0xf
	B57600   = 0x1001
	B115200  = 0x1002
	B230400  = 0x1003
	B460800  = 0x1004
	B500000  = 0x1005
	B576000  = 0x1006
	B921600  = 0x1007
	B1000000 = 0x1008
	B1152000 = 0x1009
	B1500000 = 0x100a
	B2000000 = 0x100b
	B2500000 = 0x100c
	B3000000 = 0x100d
	B3500000 = 0x100e
	B4000000 = 0x100f
	CBAUD    = 0x100F
	BOTHER   = 0x1000
	CS5      = 0
	CS6      = 0x10
	CS7      = 0x20
	PARODD   = 0x200
	HUPCL    = 0x400
	CMSPAR   = 0x40000000
	CRTSCTS  = 0x80000000
	OLCUC    = 0x2
	OCRNL    = 0x8
	ONOCR    = 0x10
	ONLRET   = 0x20
	OFILL    = 0x40
	OFDEL    = 0x80
	NLDLY    = 0x100
	NL0      = 0
	NL1      = 0x100
	CRDLY    = 0x600
	CR0      = 0
	TABDLY   = 0x1800
	TAB0     = 0
	TAB3     = 0x1800
	BSDLY    = 0x2000
	BS0      = 0
	VTDLY    = 0x4000
	VT0      = 0
	FFDLY    = 0x8000
	FF0      = 0
	IMAXBEL  = 0x2000
	XCASE    = 0x4
	ECHOCTL  = 0x200
	ECHOPRT  = 0x400
	ECHOKE   = 0x800
	PENDIN   = 0x4000
	VSWTC    = 7
	VSTART   = 8
	VSTOP    = 9
	VSUSP    = 10
	VEOL     = 11
	VREPRINT = 12
	VDISCARD = 13
	VWERASE  = 14
	VLNEXT   = 15
	VEOL2    = 16

	TCSBRK     = 0x5409
	TCSBRKP    = 0x5425
	TCXONC     = 0x540A
	TCFLSH     = 0x540B
	TCIFLUSH   = 0
	TCOFLUSH   = 1
	TCIOFLUSH  = 2
	TIOCEXCL   = 0x540C
	TIOCNXCL   = 0x540D
	TIOCOUTQ   = 0x5411
	TIOCMGET   = 0x5415
	TIOCMBIS   = 0x5416
	TIOCMBIC   = 0x5417
	TIOCMSET   = 0x5418
	TIOCSBRK   = 0x5427
	TIOCCBRK   = 0x5428
	TIOCGPTN   = 0x80045430
	TIOCSPTLCK = 0x40045431
	TIOCM_DTR  = 0x2
	TIOCM_RTS  = 0x4
	TIOCM_CTS  = 0x20
	TIOCM_CAR  = 0x40
	TIOCM_CD   = 0x40
	TIOCM_RNG  = 0x80
	TIOCM_RI   = 0x80
	TIOCM_DSR  = 0x100
	ISIG       = 0x1
	ICANON     = 0x2
	ECHO       = 0x8
	ECHOE      = 0x10
	ECHOK      = 0x20
	ECHONL     = 0x40
	NOFLSH     = 0x80
	TOSTOP     = 0x100
	IEXTEN     = 0x8000
	VINTR      = 0
	VQUIT      = 1
	VERASE     = 2
	VKILL      = 3
	VEOF       = 4
	VTIME      = 5
	VMIN       = 6
)

var tty = Termios{
	Iflag: ICRNL | IXON | BRKINT, Oflag: OPOST | ONLCR, Cflag: CS8 | CREAD | B38400,
	Lflag: ISIG | ICANON | ECHO | ECHOE | ECHOK | IEXTEN,
	Cc:    [32]uint8{VINTR: 3, VQUIT: 28, VERASE: 127, VKILL: 21, VEOF: 4, VMIN: 1},
}

func isConsole(fd int) bool {
	if fd >= 0 && fd < firstFD {
		return !redirected(fd)
	}
	d := descriptorOf(fd)
	return d != nil && d.kind == console
}

func screenSize() (cols, rows uint32) {
	// A Pos of two numbers: in a register, on 386 in memory whose
	// address comes first
	if goarch.PtrSize == 4 {
		var pos [2]uint32
		call(zdos.ConsoleApi.ScreenSize, uintptr(unsafe.Pointer(&pos)))
		return pos[0], pos[1]
	}
	r, _ := call(zdos.ConsoleApi.ScreenSize)
	return uint32(r), uint32(uint64(r) >> 32)
}

func ioctl(fd int, req uint, arg unsafe.Pointer) Errno {
	if d := descriptorOf(fd); d != nil && d.kind == serial {
		return serialIoctl(fd, req, arg)
	}
	if !isConsole(fd) {
		if req == FIONREAD && descriptorOf(fd) != nil {
			*(*int32)(arg) = 0
			if ready(fd, pollIn) {
				*(*int32)(arg) = 1
			}
			return 0
		}
		return ENOTTY
	}
	switch req {
	case TCGETS:
		*(*Termios)(arg) = tty
	case TCSETS, TCSETSW, TCSETSF:
		old := tty.Lflag
		tty = *(*Termios)(arg)
		if (old^tty.Lflag)&ISIG != 0 {
			asKey := uintptr(0)
			if tty.Lflag&ISIG == 0 {
				asKey = 1
			}
			call(zdos.ProgramsApi.SetCtrlC, asKey)
		}
	case TIOCGWINSZ:
		cols, rows := screenSize()
		*(*Winsize)(arg) = Winsize{Row: uint16(rows), Col: uint16(cols)}
	case TIOCGPGRP:
		*(*int32)(arg) = int32(Getpid())
	case TIOCSPGRP, TIOCSWINSZ, TIOCSCTTY, TIOCNOTTY:
	case FIONREAD:
		*(*int32)(arg) = int32(len(stdin.line))
		if len(stdin.line) == 0 && keyWaits(0) {
			*(*int32)(arg) = 1
		}
	default:
		return EINVAL
	}
	return 0
}

// SERIAL PORTS: COM1 ... with files.serial

type serialConfig struct {
	size, baud                          uint32
	dataBits, parity, stopBits, readAny uint8
	lines                               uint32
	total, interval                     int32
	received, sending                   uint32
}

var bauds = map[uint32]uint32{
	B50:      50,
	B75:      75,
	B110:     110,
	B134:     134,
	B150:     150,
	B200:     200,
	B300:     300,
	B600:     600,
	B1200:    1200,
	B1800:    1800,
	B2400:    2400,
	B4800:    4800,
	B9600:    9600,
	B19200:   19200,
	B38400:   38400,
	B57600:   57600,
	B115200:  115200,
	B230400:  230400,
	B460800:  460800,
	B500000:  500000,
	B576000:  576000,
	B921600:  921600,
	B1000000: 1000000,
	B1152000: 1152000,
	B1500000: 1500000,
	B2000000: 2000000,
	B2500000: 2500000,
	B3000000: 3000000,
	B3500000: 3500000,
	B4000000: 4000000,
}

func serialCall(fd int, op uintptr, c *serialConfig) Errno {
	if c == nil {
		c = new(serialConfig)
	}
	c.size = uint32(unsafe.Sizeof(*c))
	if err := done(call(zdos.FilesApi.Serial, handleOf(fd), op, uintptr(unsafe.Pointer(c)))); err != nil {
		return err.(Errno)
	}
	return 0
}

const (
	serialGet      = 0
	serialSet      = 1
	serialDropIn   = 2
	serialDropOut  = 3
	serialBreak    = 4
	serialBreakEnd = 5
)

var serialLines = [...]struct{ zdos, linux uint32 }{{1, TIOCM_DTR}, {2, TIOCM_RTS}, {0x10, TIOCM_CTS}, {0x20, TIOCM_DSR}, {0x40, TIOCM_RI}, {0x80, TIOCM_CD}}

func serialIoctl(fd int, req uint, arg unsafe.Pointer) Errno {
	var c serialConfig
	if e := serialCall(fd, serialGet, &c); e != 0 {
		return e
	}
	switch req {
	case TCGETS, TCGETS2:
		t := Termios{Cflag: CREAD | CLOCAL}
		for code, b := range bauds {
			if b == c.baud {
				t.Cflag |= code
			}
		}
		t.Ispeed, t.Ospeed = c.baud, c.baud
		t.Cflag |= uint32(c.dataBits-5) << 4
		switch c.parity {
		case 1:
			t.Cflag |= PARENB | PARODD
		case 2:
			t.Cflag |= PARENB
		case 3:
			t.Cflag |= PARENB | PARODD | CMSPAR
		case 4:
			t.Cflag |= PARENB | CMSPAR
		}
		if c.stopBits == 2 {
			t.Cflag |= CSTOPB
		}
		// Reading: as TCSETS set it
		switch {
		case c.total < 0 && c.readAny != 0:
			t.Cc[VMIN] = 1
		case c.total < 0:
			t.Cc[VMIN] = 1
			t.Cc[VTIME] = uint8(min(max(c.interval, 0)/100, 255))
		default:
			t.Cc[VTIME] = uint8(min(c.total/100, 255))
		}
		*(*Termios)(arg) = t
	case TCSETS, TCSETSW, TCSETSF, TCSETS2:
		t := (*Termios)(arg)
		if b, ok := bauds[t.Cflag&CBAUD]; ok {
			c.baud = b
		} else if t.Cflag&CBAUD == BOTHER {
			c.baud = t.Ospeed
		}
		c.dataBits = uint8(t.Cflag&CSIZE>>4) + 5
		c.parity = 0
		if t.Cflag&PARENB != 0 {
			c.parity = 2
			if t.Cflag&PARODD != 0 {
				c.parity = 1
			}
			if t.Cflag&CMSPAR != 0 {
				c.parity = 5 - c.parity // mark 3, space 4
				if t.Cflag&PARODD != 0 {
					c.parity = 3
				} else {
					c.parity = 4
				}
			}
		}
		c.stopBits = 1
		if t.Cflag&CSTOPB != 0 {
			c.stopBits = 2
		}
		c.readAny, c.total, c.interval = 1, -1, -1
		if t.Cc[VMIN] == 0 {
			c.total = int32(t.Cc[VTIME]) * 100
		}
		if req == TCSETSF {
			serialCall(fd, serialDropIn, nil)
		}
		return serialCall(fd, serialSet, &c)
	case TIOCMGET:
		v := uint32(0)
		for _, l := range serialLines {
			if c.lines&l.zdos != 0 {
				v |= l.linux
			}
		}
		*(*uint32)(arg) = v
	case TIOCMSET, TIOCMBIS, TIOCMBIC:
		v := uint32(0)
		for _, l := range serialLines[:2] {
			if *(*uint32)(arg)&l.linux != 0 {
				v |= l.zdos
			}
		}
		switch req {
		case TIOCMSET:
			c.lines = v
		case TIOCMBIS:
			c.lines = c.lines&3 | v
		default:
			c.lines = c.lines & 3 &^ v
		}
		return serialCall(fd, serialSet, &c)
	case FIONREAD:
		*(*int32)(arg) = int32(c.received)
	case TIOCOUTQ:
		*(*int32)(arg) = int32(c.sending)
	case TCFLSH:
		how := uintptr(arg)
		if how != TCOFLUSH {
			serialCall(fd, serialDropIn, nil)
		}
		if how != TCIFLUSH {
			serialCall(fd, serialDropOut, nil)
		}
	case TIOCSBRK:
		return serialCall(fd, serialBreak, nil)
	case TIOCCBRK:
		return serialCall(fd, serialBreakEnd, nil)
	case TCSBRK, TCSBRKP, TCXONC, TIOCEXCL, TIOCNXCL:
	default:
		return ENOTTY
	}
	return 0
}

// readRaw reads keys as the bytes a terminal sends for them.
func readRaw(p []byte) int {
	n := 0
	for n < len(p) {
		// Another goroutine may change them while this one waits
		least, pause := int(tty.Cc[VMIN]), int(tty.Cc[VTIME])*100
		if len(stdin.line) > 0 {
			c := copy(p[n:], stdin.line)
			stdin.line = stdin.line[c:]
			n += c
			continue
		}
		if n > 0 && n >= least {
			break
		}
		wait := -1
		if least == 0 || n > 0 && pause > 0 {
			wait = pause
		}
		if wait >= 0 && !keyWaits(wait) {
			break
		}
		if wait < 0 && !keyWaits(100) {
			continue
		}
		stdin.line = keyBytes(readKey())
	}
	return n
}

var scanBytes = [...]string{
	1: "\x1b[A", "\x1b[B", "\x1b[C", "\x1b[D", "\x1b[H", "\x1b[F", "\x1b[2~", "\x1b[3~", "\x1b[5~", "\x1b[6~",
	11: "\x1bOP", "\x1bOQ", "\x1bOR", "\x1bOS", "\x1b[15~", "\x1b[17~", "\x1b[18~", "\x1b[19~", "\x1b[20~", "\x1b[21~",
	21: "\x1b[23~", "\x1b[24~", "\x1b",
}

const (
	modShift = 0x3
	modCtrl  = 0xC
	modAlt   = 0x30
)

func keyBytes(k key) (b []byte) {
	c := k.char
	if c == 0 {
		if int(k.scan) >= len(scanBytes) {
			return nil
		}
		s := scanBytes[k.scan]
		m := byte(0)
		if k.mods&modShift != 0 {
			m |= 1
		}
		if k.mods&modAlt != 0 {
			m |= 2
		}
		if k.mods&modCtrl != 0 {
			m |= 4
		}
		if m == 0 || len(s) < 3 {
			return []byte(s)
		}
		// xterm's: ESC [ 1 ; m A, ESC [ 3 ; m ~
		last := s[len(s)-1]
		if last == '~' {
			return append([]byte(s[:len(s)-1]), ';', '1'+m, '~')
		}
		return []byte{0x1b, '[', '1', ';', '1' + m, last}
	}
	if k.mods&modAlt != 0 && k.mods&modCtrl == 0 {
		b = append(b, 0x1b)
	}
	if c == '\t' && k.mods&modShift != 0 {
		return []byte("\x1b[Z")
	}
	if c == '\r' && tty.Iflag&ICRNL != 0 {
		c = '\n'
	} else if c == '\b' {
		c = 127
	}
	from := len(b)
	switch {
	case c < 0x80:
		b = append(b, byte(c))
	case c < 0x800:
		b = append(b, 0xC0|byte(c>>6), 0x80|byte(c&0x3F))
	default:
		b = append(b, 0xE0|byte(c>>12), 0x80|byte(c>>6&0x3F), 0x80|byte(c&0x3F))
	}
	if tty.Lflag&ECHO != 0 && c >= ' ' && c != 127 {
		Write(Stdout, b[from:])
	}
	return b
}

// SYSTEM CALLS BY NUMBER: those modules call that way

func bytesAt(p, n uintptr) []byte { return unsafe.Slice((*byte)(unsafe.Pointer(p)), n) }

func number(r int, err error) (uintptr, uintptr, Errno) {
	if err != nil {
		e, ok := err.(Errno)
		if !ok {
			e = EIO
		}
		return ^uintptr(0), 0, e
	}
	return uintptr(r), 0, 0
}

//go:uintptrescapes
func Syscall6(trap, a1, a2, a3, a4, a5, a6 uintptr) (r1, r2 uintptr, err Errno) {
	fd := int(a1)
	switch trap {
	case SYS_READ:
		return number(Read(fd, bytesAt(a2, a3)))
	case SYS_WRITE:
		return number(Write(fd, bytesAt(a2, a3)))
	case SYS_CLOSE:
		return number(0, Close(fd))
	case SYS_IOCTL:
		if e := ioctl(fd, uint(a2), unsafe.Pointer(a3)); e != 0 {
			return ^uintptr(0), 0, e
		}
		return 0, 0, 0
	case SYS_READV, SYS_WRITEV:
		total := 0
		for _, v := range unsafe.Slice((*Iovec)(unsafe.Pointer(a2)), a3) {
			if v.Len == 0 {
				continue
			}
			f := Read
			if trap == SYS_WRITEV {
				f = Write
			}
			n, err := f(fd, unsafe.Slice(v.Base, v.Len))
			if err != nil {
				if total > 0 {
					break
				}
				return number(n, err)
			}
			total += n
			if n < int(v.Len) {
				break
			}
		}
		return uintptr(total), 0, 0
	case SYS_MSYNC:
		return number(0, Msync(bytesAt(a1, a2), int(a3)))
	case SYS_MUNMAP:
		return number(0, Munmap(bytesAt(a1, a2)))
	case SYS_MADVISE, SYS_FADVISE64:
		return 0, 0, 0
	case SYS_GETPID, SYS_GETTID:
		return uintptr(Getpid()), 0, 0
	case SYS_FCNTL:
		switch int(a2) {
		case F_GETFL:
			return number(FdFlags(fd))
		case F_SETFL:
			return number(0, SetNonblock(fd, a3&O_NONBLOCK != 0))
		case F_GETFD, F_SETFD:
			return 0, 0, 0
		case F_DUPFD, 0x406:
			return number(Dup(fd))
		case F_GETLK, F_SETLK, F_SETLKW:
			return number(0, FcntlFlock(a1, int(a2), (*Flock_t)(unsafe.Pointer(a3))))
		}
		return ^uintptr(0), 0, EINVAL
	case SYS_FLOCK:
		return number(0, Flock(fd, int(a2)))
	case SYS_EPOLL_CREATE1:
		return number(EpollCreate1(0))
	case SYS_EPOLL_CTL:
		return number(0, EpollCtl(fd, int(a2), int(a3), (*EpollEvent)(unsafe.Pointer(a4))))
	case SYS_EPOLL_WAIT, SYS_EPOLL_PWAIT:
		return number(EpollWait(fd, unsafe.Slice((*EpollEvent)(unsafe.Pointer(a2)), a3), int(int32(a4))))
	case SYS_EVENTFD2:
		return number(Eventfd(uint(a1), int(a2)))
	case SYS_GETRANDOM:
		return number(int(a2), RandomGet(bytesAt(a1, a2)))
	}
	return ^uintptr(0), 0, ENOSYS
}

//go:uintptrescapes
func Syscall(trap, a1, a2, a3 uintptr) (r1, r2 uintptr, err Errno) {
	return Syscall6(trap, a1, a2, a3, 0, 0, 0)
}

//go:uintptrescapes
func RawSyscall(trap, a1, a2, a3 uintptr) (r1, r2 uintptr, err Errno) {
	return Syscall6(trap, a1, a2, a3, 0, 0, 0)
}

//go:uintptrescapes
func RawSyscall6(trap, a1, a2, a3, a4, a5, a6 uintptr) (r1, r2 uintptr, err Errno) {
	return Syscall6(trap, a1, a2, a3, a4, a5, a6)
}

type Iovec struct {
	Base *byte
	Len  uint64
}

func (iov *Iovec) SetLen(length int) { iov.Len = uint64(length) }

// LOCKS

const (
	F_GETLK  = 5
	F_SETLK  = 6
	F_SETLKW = 7
	F_RDLCK  = 0
	F_WRLCK  = 1
	F_UNLCK  = 2

	FD_CLOEXEC = 1
)

type Flock_t struct {
	Type   int16
	Whence int16
	Start  int64
	Len    int64
	Pid    int32
}

func FcntlFlock(fd uintptr, cmd int, lk *Flock_t) error {
	d := descriptorOf(int(fd))
	if d == nil {
		return EBADF
	}
	start := uint64(lk.Start)
	switch lk.Whence {
	case 1:
		start += uint64(d.offset)
	case 2:
		end, err := sizeHandle(int(fd))
		if err != nil {
			return err
		}
		start += uint64(end)
	}
	h, size := handleOf(int(fd)), uint64(lk.Len)
	exclusive := uintptr(0)
	if lk.Type == F_WRLCK {
		exclusive = 1
	}
	lock := func(ms uintptr) error {
		if goarch.PtrSize == 4 {
			return done(call(zdos.FilesApi.Lock, h, uintptr(start), uintptr(start>>32), uintptr(size), uintptr(size>>32), exclusive, ms))
		}
		return done(call(zdos.FilesApi.Lock, h, uintptr(start), uintptr(size), exclusive, ms))
	}
	unlock := func() error {
		if goarch.PtrSize == 4 {
			return done(call(zdos.FilesApi.Unlock, h, uintptr(start), uintptr(start>>32), uintptr(size), uintptr(size>>32)))
		}
		return done(call(zdos.FilesApi.Unlock, h, uintptr(start), uintptr(size)))
	}
	switch {
	case cmd == F_GETLK:
		if lock(0) == nil {
			unlock()
			lk.Type = F_UNLCK
		}
		return nil
	case lk.Type == F_UNLCK:
		if err := unlock(); err != nil && err != error(EINVAL) {
			return err
		}
		return nil
	case cmd == F_SETLKW:
		return lock(^uintptr(0))
	}
	return lock(0)
}

// MAPPED FILES

// ZDOS has none: a mapping is memory with the file's data. What this
// program writes to the file gets into it; what is written into a shared
// one gets to the file with Msync and Munmap.

const (
	PROT_NONE     = 0
	PROT_READ     = 1
	PROT_WRITE    = 2
	PROT_EXEC     = 4
	MAP_SHARED    = 1
	MAP_PRIVATE   = 2
	MAP_FIXED     = 0x10
	MAP_ANON      = 0x20
	MAP_ANONYMOUS = 0x20
	MAP_NORESERVE = 0x4000
	MAP_POPULATE  = 0x8000
	MS_ASYNC      = 1
	MS_INVALIDATE = 2
	MS_SYNC       = 4

	MADV_NORMAL     = 0
	MADV_RANDOM     = 1
	MADV_SEQUENTIAL = 2
	MADV_WILLNEED   = 3
	MADV_DONTNEED   = 4
)

type mapping struct {
	data   []byte
	offset int64
	path   string
	saved  []byte // shared and written to: data as the file has it
}

type mappings struct {
	any  atomic.Bool
	mu   sync.Mutex
	list []*mapping
}

var maps mappings

func (m *mappings) written(path string, p []byte, offset int64) {
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, x := range m.list {
		if x.path != path || x.path == "" {
			continue
		}
		from, to := max(offset, x.offset), min(offset+int64(len(p)), x.offset+int64(len(x.data)))
		// Not what comes from the mapping itself
		if from < to && &x.data[from-x.offset] != &p[from-offset] {
			copy(x.data[from-x.offset:to-x.offset], p[from-offset:])
			if x.saved != nil {
				copy(x.saved[from-x.offset:to-x.offset], p[from-offset:])
			}
		}
	}
}

func (m *mappings) find(b []byte, remove bool) *mapping {
	m.mu.Lock()
	defer m.mu.Unlock()
	for i, x := range m.list {
		if len(b) > 0 && len(x.data) > 0 && &x.data[0] == &b[0] {
			if remove {
				m.list = append(m.list[:i:i], m.list[i+1:]...)
				m.any.Store(len(m.list) > 0)
			}
			return x
		}
	}
	return nil
}

func Mmap(fd int, offset int64, length int, prot int, flags int) (data []byte, err error) {
	if length <= 0 || offset < 0 || offset%4096 != 0 {
		return nil, EINVAL
	}
	b := make([]byte, length+4096)
	skip := int(-uintptr(unsafe.Pointer(&b[0])) & 4095)
	x := &mapping{data: b[skip : skip+length : skip+length], offset: offset}
	if flags&MAP_ANON == 0 {
		d := descriptorOf(fd)
		if d == nil || d.kind != file {
			return nil, EBADF
		}
		x.path = d.path
		for n := 0; n < length; {
			c, err := Pread(fd, x.data[n:], offset+int64(n))
			if err != nil {
				return nil, err
			}
			if c == 0 {
				break
			}
			n += c
		}
		if flags&MAP_SHARED != 0 && prot&PROT_WRITE != 0 {
			x.saved = append([]byte(nil), x.data...)
		}
	}
	maps.mu.Lock()
	maps.list = append(maps.list, x)
	maps.any.Store(true)
	maps.mu.Unlock()
	return x.data, nil
}

// flush writes the blocks that changed.
func (x *mapping) flush() error {
	if x.saved == nil {
		return nil
	}
	const block = 64 << 10
	fd := -1
	defer func() {
		if fd >= 0 {
			Close(fd)
		}
	}()
	size := int64(0)
	for at := 0; at < len(x.data); at += block {
		end := min(at+block, len(x.data))
		if string(x.data[at:end]) == string(x.saved[at:end]) {
			continue
		}
		if fd < 0 {
			var err error
			if fd, err = Open(x.path, O_RDWR, 0); err != nil {
				return err
			}
			if size, err = sizeHandle(fd); err != nil {
				return err
			}
		}
		to := min(end, int(max(0, min(size-x.offset, int64(len(x.data))))))
		if to <= at {
			break // past the file's end
		}
		if _, err := Pwrite(fd, x.data[at:to], x.offset+int64(at)); err != nil {
			return err
		}
		copy(x.saved[at:to], x.data[at:to])
	}
	return nil
}

func Msync(b []byte, flags int) error {
	x := maps.find(b, false)
	if x == nil {
		return ENOMEM
	}
	return x.flush()
}

func Munmap(b []byte) error {
	x := maps.find(b, true)
	if x == nil {
		return EINVAL
	}
	return x.flush()
}

func Madvise(b []byte, advice int) error { return nil }
func Mprotect(b []byte, prot int) error  { return nil }
func Mlock(b []byte) error               { return nil }
func Munlock(b []byte) error             { return nil }

// POLLING

type PollFd struct {
	Fd      int32
	Events  int16
	Revents int16
}

const (
	POLLIN    = 1
	POLLPRI   = 2
	POLLOUT   = 4
	POLLERR   = 8
	POLLHUP   = 0x10
	POLLNVAL  = 0x20
	POLLRDHUP = 0x2000
)

// Poll is poll(2): the console, pipes and sockets wait, files are ready.
func Poll(fds []PollFd, ms int) (n int, err error) {
	var list []pollFD
	var at []int
	for i := range fds {
		f := &fds[i]
		f.Revents = 0
		fd := int(f.Fd)
		d := descriptorOf(fd)
		switch {
		case fd < 0:
		case fd == Stdin || d != nil && d.kind == console && f.Events&POLLIN != 0:
			if len(stdin.line) > 0 {
				f.Revents = POLLIN
				n++
				break
			}
			list, at = append(list, pollFD{handle: stdinHandle, events: pollIn}), append(at, i)
		case fd < firstFD || d != nil && d.kind < pipe || d != nil && d.kind == console:
			f.Revents = f.Events & (POLLIN | POLLOUT)
			n++
		case d == nil:
			f.Revents = POLLNVAL
			n++
		default:
			list, at = append(list, pollFD{handle: int32(fd - firstFD), events: uint16(f.Events)}), append(at, i)
		}
	}
	if n > 0 {
		ms = 0
	}
	if len(list) == 0 {
		if n == 0 {
			call(zdos.TimeApi.Nap, uintptr(uint32(ms)))
		}
		return n, nil
	}
	r, e := call(zdos.FilesApi.Poll, uintptr(unsafe.Pointer(&list[0])), uintptr(len(list)), uintptr(ms))
	if int32(r) < 0 {
		return -1, failure(e)
	}
	for i, f := range list {
		fds[at[i]].Revents = int16(f.revents)
		if f.revents != 0 {
			n++
		}
	}
	return n, nil
}

type FdSet struct {
	Bits [16]int64
}

const FD_SETSIZE = 1024

func (s *FdSet) Set(fd int)        { s.Bits[fd/64] |= 1 << (uint(fd) % 64) }
func (s *FdSet) Clear(fd int)      { s.Bits[fd/64] &^= 1 << (uint(fd) % 64) }
func (s *FdSet) IsSet(fd int) bool { return s.Bits[fd/64]&(1<<(uint(fd)%64)) != 0 }
func (s *FdSet) Zero()             { *s = FdSet{} }

func Select(nfd int, r *FdSet, w *FdSet, e *FdSet, timeout *Timeval) (n int, err error) {
	var list []PollFd
	for fd := 0; fd < nfd && fd < FD_SETSIZE; fd++ {
		ev := int16(0)
		if r != nil && r.IsSet(fd) {
			ev |= POLLIN
		}
		if w != nil && w.IsSet(fd) {
			ev |= POLLOUT
		}
		if ev != 0 {
			list = append(list, PollFd{Fd: int32(fd), Events: ev})
		}
	}
	ms := -1
	if timeout != nil {
		ms = int(timeout.Sec*1000 + (timeout.Usec+999)/1000)
	}
	if _, err := Poll(list, ms); err != nil {
		return -1, err
	}
	for _, s := range []*FdSet{r, w, e} {
		if s != nil {
			s.Zero()
		}
	}
	for _, f := range list {
		if f.Revents&POLLNVAL != 0 {
			return -1, EBADF
		}
		if r != nil && f.Events&POLLIN != 0 && f.Revents&(POLLIN|POLLHUP|POLLERR) != 0 {
			r.Set(int(f.Fd))
			n++
		}
		if w != nil && f.Events&POLLOUT != 0 && f.Revents&(POLLOUT|POLLERR) != 0 {
			w.Set(int(f.Fd))
			n++
		}
	}
	return n, nil
}

// EVENT QUEUES

type EpollEvent struct {
	Events uint32
	Fd     int32
	Pad    int32
}

const (
	EPOLLIN       = 0x1
	EPOLLPRI      = 0x2
	EPOLLOUT      = 0x4
	EPOLLERR      = 0x8
	EPOLLHUP      = 0x10
	EPOLLRDHUP    = 0x2000
	EPOLLONESHOT  = 0x40000000
	EPOLLET       = 0x80000000
	EPOLL_CLOEXEC = 0x80000
	EPOLL_CTL_ADD = 1
	EPOLL_CTL_DEL = 2
	EPOLL_CTL_MOD = 3
)

type queueChange struct {
	handle int32
	op     uint32
	events uint32
	_      uint32
	data   uint64
}

type queueEvent struct {
	events uint32
	_      uint32
	data   uint64
}

func EpollCreate(size int) (fd int, err error) { return EpollCreate1(0) }

func EpollCreate1(flag int) (fd int, err error) {
	r, e := call(zdos.FilesApi.QueueCreate, 0)
	if int32(r) < 0 {
		return -1, failure(e)
	}
	return newFD(r, pipe, O_RDWR, "")
}

func EpollCtl(epfd int, op int, fd int, event *EpollEvent) error {
	d := descriptorOf(fd)
	if d == nil && (fd < 0 || fd >= firstFD) {
		return EBADF
	}
	if d == nil || d.kind != pipe && d.kind != socket {
		return EPERM
	}
	c := queueChange{handle: int32(fd - firstFD)}
	switch op {
	case EPOLL_CTL_ADD:
		c.op = 1
	case EPOLL_CTL_MOD:
		c.op = 2
	case EPOLL_CTL_DEL:
		c.op = 3
	}
	if event != nil {
		c.events = event.Events
		c.data = uint64(uint32(event.Fd)) | uint64(uint32(event.Pad))<<32
	}
	if n, e := call(zdos.FilesApi.QueueEvents, handleOf(epfd), uintptr(unsafe.Pointer(&c)), 1); int32(n) < 0 {
		return failure(e)
	}
	return nil
}

func EpollWait(epfd int, events []EpollEvent, msec int) (n int, err error) {
	if len(events) == 0 {
		return -1, EINVAL
	}
	list := make([]queueEvent, min(len(events), 256))
	r, e := call(zdos.FilesApi.QueueEvents, handleOf(epfd), 0, 0, uintptr(unsafe.Pointer(&list[0])), uintptr(len(list)), uintptr(msec))
	if int32(r) < 0 {
		return -1, failure(e)
	}
	for i, q := range list[:r] {
		events[i] = EpollEvent{Events: q.events, Fd: int32(uint32(q.data)), Pad: int32(q.data >> 32)}
	}
	return int(r), nil
}

const (
	EFD_SEMAPHORE = 1
	EFD_NONBLOCK  = 0x800
	EFD_CLOEXEC   = 0x80000
)

func Eventfd(initval uint, flags int) (fd int, err error) {
	z := uintptr(flags & EFD_SEMAPHORE)
	f := O_RDWR
	if flags&EFD_NONBLOCK != 0 {
		z |= 2
		f |= O_NONBLOCK
	}
	r, e := call(zdos.ThreadsApi.CounterCreate, uintptr(initval), z)
	if int32(r) < 0 {
		return -1, failure(e)
	}
	return newFD(r, pipe, f, "")
}

// OTHERS

const (
	PathMax = 1024

	R_OK = 4
	W_OK = 2
	X_OK = 1
	F_OK = 0

	SO_REUSEPORT       = 110
	TCP_KEEPIDLE       = 111
	TCP_KEEPINTVL      = 112
	TCP_KEEPCNT        = 113
	TCP_USER_TIMEOUT   = 114
	TCP_FASTOPEN       = 115
	TCP_DEFER_ACCEPT   = 116
	SO_RCVTIMEO        = 117
	SO_SNDTIMEO        = 118
	TCP_QUICKACK       = 119
	SO_BINDTODEVICE    = 120
	IP_TOS             = 121
	IP_MULTICAST_IF    = 122
	IP_MULTICAST_TTL   = 123
	IP_MULTICAST_LOOP  = 124
	IP_ADD_MEMBERSHIP  = 125
	IP_DROP_MEMBERSHIP = 126

	MSG_DONTWAIT = 2
	MSG_NOSIGNAL = 4

	SOCK_CLOEXEC  = 0
	SOCK_NONBLOCK = 0x800
)

func Access(path string, mode uint32) error {
	var st Stat_t
	if err := Stat(path, &st); err != nil {
		return err
	}
	if mode&W_OK != 0 && st.Attrs&FILE_ATTRIBUTE_READONLY != 0 {
		return EACCES
	}
	return nil
}

func Accept4(fd int, flags int) (nfd int, sa Sockaddr, err error) {
	nfd, sa, err = Accept(fd)
	if err == nil && flags&SOCK_NONBLOCK != 0 {
		err = SetNonblock(nfd, true)
	}
	return
}

func Pipe2(p []int, flags int) error {
	err := Pipe(p)
	if err == nil && flags&O_NONBLOCK != 0 {
		SetNonblock(p[0], true)
		SetNonblock(p[1], true)
	}
	return err
}

func Fdatasync(fd int) error { return Fsync(fd) }
func Sync()                  {}

func Getpgrp() int                                  { return Getpid() }
func Getpgid(pid int) (pgid int, err error)         { return pid, nil }
func Setpgid(pid int, pgid int) error               { return nil }
func Setsid() (pid int, err error)                  { return Getpid(), nil }
func Getpriority(which, who int) (int, error)       { return 0, nil }
func Setpriority(which, who int, p int) error       { return nil }
func Setrlimit(which int, lim *Rlimit) error        { return ENOSYS }
func Mkfifo(path string, mode uint32) error         { return ENOTSUP }
func Mknod(path string, mode uint32, dev int) error { return ENOTSUP }
func Chroot(path string) error                      { return ENOTSUP }

type Statfs_t struct {
	Type    int64
	Bsize   int64
	Blocks  uint64
	Bfree   uint64
	Bavail  uint64
	Files   uint64
	Ffree   uint64
	Namelen int64
	Frsize  int64
	Flags   int64
}

type driveInfo struct {
	size, free           uint64
	serial               uint32
	letter               uint8
	_                    [4]uint8
	fileSystem, labelLen uint8
	label                [64]uint8
	_                    [4]uint8
	blockSize            uint32
}

// Statfs tells about the drive that path is on.
func Statfs(path string, buf *Statfs_t) error {
	full, err := FullPath(path)
	if err != nil {
		return err
	}
	var d driveInfo
	if err := done(call(zdos.DrivesApi.Info, uintptr(full[0]), uintptr(unsafe.Pointer(&d)))); err != nil {
		return err
	}
	b := uint64(max(d.blockSize, 512))
	*buf = Statfs_t{Type: int64(d.fileSystem), Bsize: int64(b), Frsize: int64(b), Blocks: d.size / b,
		Bfree: d.free / b, Bavail: d.free / b, Namelen: 255}
	return nil
}

func Fstatfs(fd int, buf *Statfs_t) error {
	d := descriptorOf(fd)
	if d == nil || d.path == "" {
		return EBADF
	}
	return Statfs(d.path, buf)
}

type Sysinfo_t struct {
	Uptime    int64
	Loads     [3]uint64
	Totalram  uint64
	Freeram   uint64
	Sharedram uint64
	Bufferram uint64
	Totalswap uint64
	Freeswap  uint64
	Procs     uint16
	Totalhigh uint64
	Freehigh  uint64
	Unit      uint32
}

func Sysinfo(info *Sysinfo_t) error {
	var i systemInfo
	call(zdos.ProgramsApi.SystemInfo, uintptr(unsafe.Pointer(&i)))
	ms, _ := call64(zdos.TimeApi.Millis)
	*info = Sysinfo_t{Uptime: ms / 1000, Totalram: i.total, Freeram: i.free, Unit: 1}
	return nil
}

func Getrusage(who int, rusage *Rusage) error { return ENOSYS }

const O_NOCTTY = 0x100

// Descriptors can't be passed to other programs.
func UnixRights(fds ...int) []byte { return nil }

const (
	SOL_TCP = IPPROTO_TCP
	SOL_IP  = IPPROTO_IP
	SOL_UDP = IPPROTO_UDP

	IPV6_MULTICAST_IF   = 130
	IPV6_MULTICAST_LOOP = 131
	IPV6_MULTICAST_HOPS = 132
	IPV6_JOIN_GROUP     = 133
	IPV6_LEAVE_GROUP    = 134

	O_ASYNC  = 0x2000
	O_DIRECT = 0x4000
	O_DSYNC  = 0x1000
	SIGIO    = SIGPOLL
	F_SETOWN = 8
	F_GETOWN = 9

	MADV_HUGEPAGE = 14
	MADV_FREE     = 8
)

type RawSockaddrUnix struct {
	Family uint16
	Path   [108]int8
}

const (
	FALLOC_FL_KEEP_SIZE  = 1
	FALLOC_FL_PUNCH_HOLE = 2
)

// Fallocate makes the file as long as that; there is no other way to
// reserve room on the disk.
func Fallocate(fd int, mode uint32, off int64, length int64) error {
	if mode != 0 {
		return ENOTSUP
	}
	size, err := sizeHandle(fd)
	if err != nil || size >= off+length {
		return err
	}
	return Ftruncate(fd, off+length)
}

const (
	RUSAGE_SELF     = 0
	RUSAGE_CHILDREN = -1

	ENOATTR = ENODATA

	MSG_OOB     = 0x1000
	MSG_WAITALL = 0x2000

	DT_UNKNOWN = 0
	DT_FIFO    = 1
	DT_CHR     = 2
	DT_DIR     = 4
	DT_BLK     = 6
	DT_REG     = 8
	DT_LNK     = 10
	DT_SOCK    = 12
)

type Dirent struct {
	Ino    uint64
	Off    int64
	Reclen uint16
	Type   uint8
	Name   [256]int8
	_      [5]byte
}

// ReadDirent gives the folder's next entries as Linux's getdents64.
func ReadDirent(fd int, buf []byte) (n int, err error) {
	for len(buf)-n >= int(unsafe.Sizeof(Dirent{})) {
		var st Stat_t
		name, err := ReadDirEntry(fd, &st)
		if err != nil || name == "" {
			return n, err
		}
		e := (*Dirent)(unsafe.Pointer(&buf[n]))
		l := min(len(name), 255)
		size := (int(unsafe.Offsetof(e.Name)) + l + 1 + 7) &^ 7
		*e = Dirent{Ino: st.Ino, Reclen: uint16(size), Type: DT_REG}
		if st.Mode&S_IFMT == S_IFDIR {
			e.Type = DT_DIR
		}
		copy(unsafe.Slice((*byte)(unsafe.Pointer(&e.Name)), 256), name[:l])
		n += size
	}
	return n, nil
}

func Sendmsg(fd int, p, oob []byte, to Sockaddr, flags int) error {
	_, err := SendmsgN(fd, p, oob, to, flags)
	return err
}

// A descriptor's number is ZDOS's choice: there is no dup2.
func Dup2(oldfd int, newfd int) error            { return ENOTSUP }
func Dup3(oldfd int, newfd int, flags int) error { return ENOTSUP }

func Utimes(path string, tv []Timeval) error {
	if len(tv) != 2 {
		return EINVAL
	}
	return UtimesNano(path, []Timespec{{tv[0].Sec, tv[0].Usec * 1000}, {tv[1].Sec, tv[1].Usec * 1000}})
}

func Setuid(uid int) error       { return ENOTSUP }
func Setgid(gid int) error       { return ENOTSUP }
func Setgroups(gids []int) error { return ENOTSUP }
func Gettid() int                { return Getpid() }

const (
	GRND_NONBLOCK = 1
	GRND_RANDOM   = 2

	MSG_CTRUNC   = 0x8
	MSG_TRUNC    = 0x20
	MSG_ERRQUEUE = 0x4000

	SEEK_SET = 0
	SEEK_CUR = 1
	SEEK_END = 2

	O_NDELAY = O_NONBLOCK
)

type Utsname struct {
	Sysname, Nodename, Release, Version, Machine, Domainname [65]int8
}

func Uname(u *Utsname) error {
	*u = Utsname{}
	for i, c := range []byte("ZDOS") {
		u.Sysname[i] = int8(c)
	}
	for i, c := range []byte("zdos") {
		u.Nodename[i] = int8(c)
	}
	v := OSVersion()
	u.Release = [65]int8{'0' + int8(v[0]), '.', '0' + int8(v[1]), '.', '0' + int8(v[2])}
	for i, c := range []byte(goarch.GOARCH) {
		u.Machine[i] = int8(c)
	}
	return nil
}
