// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package syscall

import (
	"internal/runtime/zdos"
	"sync"
	"unsafe"
)

// Lock against a descriptor reaching a program by chance: programs get
// only the streams given. For the packages that use it.
var ForkLock sync.RWMutex

type ProcAttr struct {
	Dir   string
	Env   []string
	Files []uintptr
	Sys   *SysProcAttr
}

type SysProcAttr struct {
	CmdLine string // the arguments as they are, in place of argv[1:]

	// For programs written for Unix: without effect
	Chroot     string
	Credential *Credential
	Setsid     bool
	Setpgid    bool
	Setctty    bool
	Noctty     bool
	Foreground bool
	Ctty       int
	Pgid       int
	Pdeathsig  Signal
}

type Credential struct {
	Uid         uint32
	Gid         uint32
	Groups      []uint32
	NoSetGroups bool
}

// A WaitStatus has the exit code, above it the signal that ended the program.
type WaitStatus uint32

func (w WaitStatus) Exited() bool { return w>>8 == 0 }
func (w WaitStatus) ExitStatus() int {
	if !w.Exited() {
		return -1
	}
	return int(w & 0xFF)
}
func (w WaitStatus) Signaled() bool { return w>>8 != 0 }
func (w WaitStatus) Signal() Signal {
	if !w.Signaled() {
		return -1
	}
	return Signal(w >> 8)
}
func (w WaitStatus) CoreDump() bool     { return false }
func (w WaitStatus) Stopped() bool      { return false }
func (w WaitStatus) Continued() bool    { return false }
func (w WaitStatus) StopSignal() Signal { return -1 }
func (w WaitStatus) TrapCause() int     { return -1 }

type Rusage struct {
	Utime Timeval
	Stime Timeval
}

// maxArgs is the longest line of arguments ZDOS gives a program.
const maxArgs = 4096

// maxVars is the most variables ZDOS gives a program.
const maxVars = 48

// EscapeArg is s quoted as ZDOS's programs take their arguments apart.
func EscapeArg(s string) string { return string(appendArg(nil, s)) }

func appendArg(b []byte, s string) []byte {
	quote := len(s) == 0
	for i := 0; i < len(s); i++ {
		if s[i] == ' ' || s[i] == '\t' || s[i] == '"' {
			quote = true
		}
	}
	if !quote {
		return append(b, s...)
	}
	b = append(b, '"')
	slashes := 0
	for i := 0; i < len(s); i++ {
		switch s[i] {
		case '\\':
			slashes++
		case '"':
			for ; slashes >= 0; slashes-- {
				b = append(b, '\\')
			}
			slashes = 0
		default:
			slashes = 0
		}
		b = append(b, s[i])
	}
	for ; slashes > 0; slashes-- {
		b = append(b, '\\')
	}
	return append(b, '"')
}

type spawnOptions struct {
	size                     uint32
	priority                 int32
	input, output, err, term int32
}

const (
	nulStream    = -3
	callerOutput = -4
	callerError  = -5
)

// A child's stream: one of this program's descriptors
func stream(files []uintptr, i int) (int32, error) {
	if i >= len(files) || files[i] == ^uintptr(0) {
		return nulStream, nil
	}
	fd := int(files[i])
	if fd < firstFD {
		switch {
		case i == 0 && fd == Stdin:
			return -1, nil // the same
		case i > 0 && fd == Stdout:
			return callerOutput, nil
		case i > 0 && fd == Stderr:
			return callerError, nil
		}
		return 0, ENOTSUP
	}
	if descriptorOf(fd) == nil {
		return 0, EBADF
	}
	return int32(fd - firstFD), nil
}

func isBatch(path string) bool {
	if len(path) < 4 {
		return false
	}
	e := path[len(path)-4:]
	return sameName(e, ".BAT") || sameName(e, ".CMD")
}

func StartProcess(argv0 string, argv []string, attr *ProcAttr) (pid int, handle uintptr, err error) {
	if attr == nil {
		attr = &ProcAttr{}
	}
	if len(attr.Files) > 3 {
		return 0, 0, ENOTSUP // only the standard streams
	}
	if argv0 == "" {
		return 0, 0, ENOENT
	}
	o := spawnOptions{size: uint32(unsafe.Sizeof(spawnOptions{})), priority: -1, term: -1}
	if o.input, err = stream(attr.Files, 0); err != nil {
		return 0, 0, err
	}
	if o.output, err = stream(attr.Files, 1); err != nil {
		return 0, 0, err
	}
	if o.err, err = stream(attr.Files, 2); err != nil {
		return 0, 0, err
	}

	path := fullPath(argv0)
	var line []byte
	if isBatch(path) {
		line = appendArg([]byte("-c "), path)
		if path, _ = Getenv("COMSPEC"); path == "" {
			path = `C:\COMMAND.APP`
		}
	}
	if attr.Sys != nil && attr.Sys.CmdLine != "" {
		line = append(line, attr.Sys.CmdLine...)
	} else if len(argv) > 1 {
		for _, a := range argv[1:] {
			if len(line) > 0 {
				line = append(line, ' ')
			}
			line = appendArg(line, a)
		}
	}
	if len(line) > maxArgs {
		return 0, 0, E2BIG
	}

	env := attr.Env
	if env == nil {
		env = Environ()
	}
	var vars []byte
	n := 0
	for _, v := range env {
		if i := 0; len(v) > 0 {
			for i < len(v) && v[i] != '=' {
				i++
			}
			if i == 0 || i >= len(v)-1 {
				continue // a variable without a value isn't one
			}
			n++
			vars = append(vars, v...)
			vars = append(vars, 0)
		}
	}

	if n > maxVars {
		return 0, 0, E2BIG
	}

	if attr.Dir != "" {
		cwdLock.Lock()
		defer cwdLock.Unlock()
		old, err := getcwd()
		if err != nil {
			return 0, 0, err
		}
		if err := chdir(attr.Dir); err != nil {
			return 0, 0, err
		}
		defer chdir(old)
	} else {
		cwdLock.RLock()
		defer cwdLock.RUnlock()
	}
	r, e := call(zdos.TasksApi.SpawnEnv, uintptr(unsafe.Pointer(unsafe.StringData(path))), uintptr(len(path)),
		uintptr(buf(line)), uintptr(len(line)), uintptr(unsafe.Pointer(&o)), uintptr(buf(vars)), uintptr(len(vars)))
	if int32(r) < 0 {
		return 0, 0, failure(e)
	}
	return int(int32(r)), 0, nil
}

type taskEnd struct {
	id           uint32
	code, signal uint8
	_            uint16
}

const WNOHANG = 1

// Exec is for code of Unix: ZDOS can't replace a running program.
func Exec(argv0 string, argv []string, envv []string) (err error) { return ENOSYS }

func Wait4(pid int, wstatus *WaitStatus, options int, rusage *Rusage) (wpid int, err error) {
	var end taskEnd
	if pid > 0 && options&WNOHANG == 0 {
		err = done(call(zdos.TasksApi.WaitEnd, uintptr(pid), uintptr(unsafe.Pointer(&end))))
	} else if pid == -1 {
		r, e := call(zdos.TasksApi.WaitAny, uintptr(options&WNOHANG), uintptr(unsafe.Pointer(&end)))
		if int32(r) < 0 {
			err = failure(e)
		} else if r == 0 {
			return 0, nil
		}
	} else {
		return -1, EINVAL
	}
	if err != nil {
		return -1, err
	}
	if wstatus != nil {
		*wstatus = WaitStatus(end.code) | WaitStatus(end.signal)<<8
	}
	if rusage != nil {
		*rusage = Rusage{}
	}
	return int(end.id), nil
}

func Getpid() int {
	r, _ := call(zdos.TasksApi.Id)
	return int(r)
}

func Getppid() int {
	r, _ := call(zdos.TasksApi.Parent)
	return int(r)
}

func Kill(pid int, signum Signal) error {
	if pid < -1 {
		pid = -pid // a process group: the program it is named after
	}
	if pid <= 0 {
		return EINVAL
	}
	r, e := call(zdos.SignalsApi.Send, uintptr(pid), uintptr(signum))
	if uint8(r) != 0 {
		return nil
	}
	if e == EINVAL || e == ENOENT || e == 0 {
		return ESRCH
	}
	return e
}
