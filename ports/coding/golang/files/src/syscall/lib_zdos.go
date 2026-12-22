// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package syscall

import (
	"internal/runtime/zdos"
	"unsafe"
)

// zdosccall is runtime.syscall_zdosccall.
func zdosccall(fn uintptr, args *[8]uintptr) (r, rHigh uintptr)

// LoadLibrary loads NAME.ZDL from the program's folder, else from \LIBS on
// the boot drive, and returns its export table. The library stays loaded
// until the program ends.
func LoadLibrary(name string) (handle uintptr, err error) {
	if len(name) > 4 && (name[len(name)-4:] == ".ZDL" || name[len(name)-4:] == ".zdl") {
		name = name[:len(name)-4]
	}
	if name == "" {
		return 0, EINVAL
	}
	p := unsafe.StringData(name)
	r, e := call(zdos.ProgramsApi.LoadLibrary, uintptr(unsafe.Pointer(p)), uintptr(len(name)))
	if r == 0 {
		return 0, failure(e)
	}
	return r, nil
}

// GetProcAddress finds the function name in a library loaded by
// LoadLibrary, by the names the library lists after its slots ("ZNAM").
func GetProcAddress(handle uintptr, name string) (proc uintptr, err error) {
	if handle == 0 {
		return 0, EINVAL
	}
	table := (*[1 << 20]uintptr)(unsafe.Pointer(handle))
	slots := table[0]
	if slots >= 1<<20-3 || table[slots+1] != 0x4D414E5A || table[slots+2] == 0 {
		return 0, ENOENT // no names
	}
	names := (*[1 << 24]byte)(unsafe.Pointer(table[slots+2]))
	slot := uintptr(1)
	for i := 0; names[i] != 0 && slot <= slots; slot++ {
		// X(name)\n
		start := i + 2
		end := start
		for names[end] != ')' && names[end] != 0 {
			end++
		}
		if string(names[start:end]) == name {
			if table[slot] == 0 {
				return 0, ENOENT
			}
			return table[slot], nil
		}
		for names[i] != '\n' && names[i] != 0 {
			i++
		}
		if names[i] == '\n' {
			i++
		}
	}
	return 0, ENOENT
}

// SyscallN calls fn, a function GetProcAddress found, with up to 8
// word-sized arguments (on 386 a 64-bit one takes two: low half first).
// r2 is the upper half of a 64-bit result on 386. err is always 0: C
// functions report their errors themselves.
//
//go:uintptrescapes
//go:noinline
func SyscallN(fn uintptr, args ...uintptr) (r1, r2 uintptr, err Errno) {
	if len(args) > 8 {
		panic("syscall: SyscallN with more than 8 arguments")
	}
	var a [8]uintptr
	copy(a[:], args)
	r1, r2 = zdosccall(fn, &a)
	return r1, r2, 0
}
