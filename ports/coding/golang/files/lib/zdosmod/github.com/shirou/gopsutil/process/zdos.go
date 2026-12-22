// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

//go:build zdos

package process

import (
	"errors"
	"syscall"
)

func zdosPids() (list []int32, err error) {
	for _, t := range syscall.Tasks() {
		list = append(list, int32(t.Id))
	}
	return list, nil
}

func zdosProcesses() (list []*Process, err error) {
	for _, t := range syscall.Tasks() {
		list = append(list, &Process{Pid: int32(t.Id)})
	}
	return list, nil
}

func zdosTask(pid int32) (syscall.Task, error) {
	for _, t := range syscall.Tasks() {
		if t.Id == uint32(pid) {
			return t, nil
		}
	}
	return syscall.Task{}, errors.New("no such process")
}

func (p *Process) zdosParent() (int32, error) {
	t, err := zdosTask(p.Pid)
	return int32(t.Parent), err
}

func (p *Process) zdosName() (string, error) {
	t, err := zdosTask(p.Pid)
	return t.Name, err
}

func (p *Process) zdosSignal(s syscall.Signal) error { return syscall.Kill(int(p.Pid), s) }

const (
	stop = syscall.SIGSTOP
	cont = syscall.SIGCONT
	term = syscall.SIGTERM
	kill = syscall.SIGKILL
)

func zdosSend(p *Process, s Signal) error { return p.zdosSignal(syscall.Signal(s)) }
