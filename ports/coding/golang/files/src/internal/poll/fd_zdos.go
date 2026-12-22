// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package poll

import "syscall"

type SysFile struct{}

func (s *SysFile) init() {}

func (s *SysFile) destroy(fd int) error {
	return CloseFunc(fd)
}

func dupCloseOnExecOld(fd int) (int, string, error) {
	newfd, err := syscall.Dup(fd)
	if err != nil {
		return -1, "dup", err
	}
	return newfd, "", nil
}

// Fchdir wraps syscall.Fchdir.
func (fd *FD) Fchdir() error {
	if err := fd.incref(); err != nil {
		return err
	}
	defer fd.decref()
	return syscall.Fchdir(fd.Sysfd)
}

// ReadDirEntry wraps syscall.ReadDirEntry.
func (fd *FD) ReadDirEntry(st *syscall.Stat_t) (string, error) {
	if err := fd.incref(); err != nil {
		return "", err
	}
	defer fd.decref()
	return syscall.ReadDirEntry(fd.Sysfd, st)
}

// Seek wraps syscall.Seek.
func (fd *FD) Seek(offset int64, whence int) (int64, error) {
	if err := fd.incref(); err != nil {
		return 0, err
	}
	defer fd.decref()
	return syscall.Seek(fd.Sysfd, offset, whence)
}
