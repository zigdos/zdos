// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package syscall

import (
	"internal/runtime/zdos"
	"unsafe"
)

// What ZDOS tells about the computer, for modules such as gopsutil and
// fsnotify (GOROOT/lib/zdosmod)

// A Task is a program or one of its threads.
type Task struct {
	Id, Parent uint32
	Priority   uint8
	State      uint8 // 1 ready, 2 running, 3 sleeping, 4 waiting, 5 ended, 6 stopped
	Name       string
	Millis     uint64 // it has run
}

func Tasks() []Task {
	type info struct {
		id, parent            uint32
		priority, _, state, _ uint8
		name                  [32]uint8
		_                     uint32
		cpu                   uint64
	}
	var list []info
	for n := 64; ; n *= 2 {
		list = make([]info, n)
		r, _ := call(zdos.TasksApi.ListAll, uintptr(unsafe.Pointer(&list[0])), uintptr(n))
		if int(r) <= n {
			list = list[:r]
			break
		}
	}
	var out []Task
	for i := range list {
		t := &list[i]
		n := 0
		for n < len(t.name) && t.name[n] != 0 {
			n++
		}
		out = append(out, Task{t.id, t.parent, t.priority, t.state, string(t.name[:n]), t.cpu})
	}
	return out
}

// CPUTimes gives milliseconds since the start: all, and those no task ran in.
func CPUTimes() (total, idle uint64) {
	var t [2]uint64
	call(zdos.TasksApi.Times, uintptr(unsafe.Pointer(&t)))
	return t[0], t[1]
}

type CPUInfo struct {
	Name string
	MHz  uint32
}

type systemInfo struct {
	version, _           [4]uint8
	total, free, largest uint64
	mhz                  uint32
	nameLen              uint8
	_                    [3]uint8
	name                 [128]uint8
}

func GetCPUInfo() CPUInfo {
	var i systemInfo
	call(zdos.ProgramsApi.SystemInfo, uintptr(unsafe.Pointer(&i)))
	return CPUInfo{string(i.name[:min(i.nameLen, 128)]), i.mhz}
}

// OSVersion is ZDOS's version: major, minor, patch.
func OSVersion() [3]uint8 {
	var i systemInfo
	call(zdos.ProgramsApi.SystemInfo, uintptr(unsafe.Pointer(&i)))
	return [3]uint8(i.version[:3])
}

type Drive struct {
	Letter     string // "C:"
	Label      string
	FileSystem string
	Size, Free uint64
}

var fileSystems = [...]string{"", "fat12", "fat16", "fat32", "minix", "ext2", "ext3", "ext4", "zfs", "ntfs", "exfat"}

func Drives() []Drive {
	var out []Drive
	for i := 0; ; i++ {
		var d driveInfo
		if r, _ := call(zdos.DrivesApi.At, uintptr(i), uintptr(unsafe.Pointer(&d))); uint8(r) == 0 {
			return out
		}
		if d.letter == 0 || d.size == 0 {
			continue
		}
		fs := ""
		if int(d.fileSystem) < len(fileSystems) {
			fs = fileSystems[d.fileSystem]
		}
		out = append(out, Drive{string(rune(d.letter)) + ":", string(d.label[:min(d.labelLen, 64)]), fs, d.size, d.free})
	}
}

// FileChanges counts the changes to files on all drives. It waits up to
// ms milliseconds (-1: no limit) for the count to be another than last.
func FileChanges(last uint32, ms int) uint32 {
	p, _ := call(zdos.FilesApi.Changes)
	if p == 0 {
		call(zdos.TimeApi.Sleep, 500) // a ZDOS without it
		return last + 1
	}
	call(zdos.ThreadsApi.FutexWait, p, uintptr(last), uintptr(ms), 1)
	return *(*uint32)(unsafe.Pointer(p))
}

// Traffic gives the interface's frames.
func (n *NetInterface) Traffic() (received, sent uint64) { return n.received, n.sent }
