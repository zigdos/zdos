// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package syscall

import (
	"internal/runtime/zdos"
	"sync"
	"unsafe"
)

// Reading the keyboard gives lines, as a terminal does: Backspace and
// Esc edit, Ctrl+Z (or Ctrl+D) on an empty line is the end.

type key struct {
	scan, char, mods, _ uint16
}

var stdin struct {
	mu   sync.Mutex
	line []byte // typed, not read yet
}

func readStdin(p []byte) (int, error) {
	if len(p) == 0 {
		return 0, nil
	}
	if redirected(Stdin) {
		n, _ := call(zdos.ConsoleApi.ReadInput, uintptr(buf(p)), uintptr(len(p)))
		return int(n), nil
	}
	return readConsole(p, stdinNonblock)
}

var stdinNonblock bool

func readConsole(p []byte, nonblock bool) (int, error) {
	if len(p) == 0 {
		return 0, nil
	}
	stdin.mu.Lock()
	defer stdin.mu.Unlock()
	if len(stdin.line) == 0 && nonblock && !keyWaits(0) {
		return -1, EAGAIN
	}
	if tty.Lflag&ICANON == 0 {
		return readRaw(p), nil
	}
	if len(stdin.line) == 0 && !typeLine() {
		return 0, nil
	}
	n := copy(p, stdin.line)
	stdin.line = stdin.line[n:]
	return n, nil
}

// keyWaits waits up to ms (-1: no limit) for a key.
func keyWaits(ms int) bool {
	p := pollFD{handle: stdinHandle, events: pollIn}
	r, _ := call(zdos.FilesApi.Poll, uintptr(unsafe.Pointer(&p)), 1, uintptr(ms))
	return int32(r) > 0
}

func readKey() key {
	// Key is a result in memory (x86: its address comes first):
	// poll_key fills one, after a wait for the keyboard
	var k key
	for {
		keyWaits(-1)
		if r, _ := call(zdos.ConsoleApi.PollKey, uintptr(unsafe.Pointer(&k))); uint8(r) != 0 {
			return k
		}
	}
}

const stdinHandle = -2

func typeLine() bool {
	var line []byte
	erase := func() {
		n := len(line) - 1
		for n > 0 && line[n]&0xC0 == 0x80 {
			n--
		}
		line = line[:n]
		Write(Stdout, []byte("\b \b"))
	}
	for {
		c := readKey().char
		switch {
		case c == '\r' || c == '\n':
			Write(Stdout, []byte("\n"))
			stdin.line = append(line, '\n')
			return true
		case (c == 0x1A || c == 4) && len(line) == 0:
			Write(Stdout, []byte("\n"))
			return false
		case c == '\b':
			if len(line) > 0 {
				erase()
			}
		case c == 0x1B:
			for len(line) > 0 {
				erase()
			}
		case c >= ' ':
			n := len(line)
			switch {
			case c < 0x80:
				line = append(line, byte(c))
			case c < 0x800:
				line = append(line, 0xC0|byte(c>>6), 0x80|byte(c&0x3F))
			default:
				line = append(line, 0xE0|byte(c>>12), 0x80|byte(c>>6&0x3F), 0x80|byte(c&0x3F))
			}
			Write(Stdout, line[n:])
		}
	}
}
