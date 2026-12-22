// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package os

import "syscall"

const (
	supportsCloseOnExec = true
)

func hostname() (name string, err error) {
	if name, ok := syscall.Getenv("HOSTNAME"); ok && name != "" {
		return name, nil
	}
	return "zdos", nil
}

// Pipe returns a connected pair of Files; reads from r return bytes written to w.
// It returns the files and an error, if any.
func Pipe() (r *File, w *File, err error) {
	var p [2]int
	if e := syscall.Pipe(p[:]); e != nil {
		return nil, nil, NewSyscallError("pipe", e)
	}
	return newFile(p[0], "|0", kindPipe, false), newFile(p[1], "|1", kindPipe, false), nil
}

var executablePath, executableErr = syscall.Getprogname()

func executable() (string, error) {
	return executablePath, executableErr
}
