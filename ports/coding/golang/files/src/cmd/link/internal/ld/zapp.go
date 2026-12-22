// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package ld

import (
	"cmd/internal/objabi"
	"cmd/internal/sys"
	"cmd/link/internal/loader"
	"internal/buildcfg"
)

// ZDOS programs (.APP): the memory image from address 0, its header
// first. Loaded anywhere, so each absolute address has an entry in the
// relocation table (Elf64_Rela, on 386 Elf32_Rel) at the end of the
// file. In memory the bss is there: the program's start (rt0) zeroes
// the table before anything else runs.

const zappHeader = 4096

var zappMagic = map[sys.ArchFamily]uint32{
	sys.AMD64:   0x3650415A, // "ZAP6"
	sys.I386:    0x3350415A, // "ZAP3"
	sys.ARM64:   0x4150415A, // "ZAPA"
	sys.RISCV64: 0x5250415A, // "ZAPR"
}

var zappRelative = map[sys.ArchFamily]uint64{
	sys.AMD64:   8,
	sys.I386:    8,
	sys.ARM64:   1027,
	sys.RISCV64: 3,
}

// The API version a program needs: 2, ZDOS 0.3.
const zappAPI = 2

// ZappInit sets the layout, for the architectures' archinit.
func ZappInit() {
	HEADR = zappHeader
	if *FlagRound == -1 {
		*FlagRound = 4096
	}
	if *FlagTextAddr == -1 {
		*FlagTextAddr = int64(HEADR)
	}
}

func asmbZapp(ctxt *Link) {
	ldr := ctxt.loader
	out := ctxt.Out
	start := Rnd(int64(Segdata.Vaddr+Segdata.Filelen), 16)
	out.SeekSet(start)

	typ := zappRelative[ctxt.Arch.Family]
	add := func(s loader.Sym) {
		if !ldr.AttrReachable(s) {
			return
		}
		relocs := ldr.Relocs(s)
		for ri := 0; ri < relocs.Count(); ri++ {
			r := relocs.At(ri)
			if r.Type() != objabi.R_ADDR || r.Siz() == 0 || r.Sym() == 0 {
				continue
			}
			rs := r.Sym()
			if r.Weak() && !ldr.AttrReachable(rs) {
				continue
			}
			if int(r.Siz()) != ctxt.Arch.PtrSize {
				ldr.Errorf(s, "%d-byte address of %s", r.Siz(), ldr.SymName(rs))
				continue
			}
			at := uint64(ldr.SymValue(s) + int64(r.Off()))
			if ctxt.Arch.PtrSize == 4 {
				out.Write32(uint32(at))
				out.Write32(uint32(typ))
				continue
			}
			out.Write64(at)
			out.Write64(typ)
			out.Write64(uint64(ldr.SymValue(rs) + r.Add()))
		}
	}
	for _, s := range ctxt.Textp {
		add(s)
	}
	for _, s := range ctxt.datap {
		add(s)
	}
	end := out.Offset()
	size := max(end, int64(Segdata.Vaddr+Segdata.Length))

	out.SeekSet(0)
	out.Write32(zappMagic[ctxt.Arch.Family])
	out.Write32(zappAPI)
	out.Write32(zappVersion())
	out.Write32(0) // a text program, 64 KB of stack or more
	out.Write64(uint64(Entryvalue(ctxt)))
	out.Write64(uint64(size))
	out.Write64(uint64(start))
	out.Write64(uint64(end))
	// Code, then read-only data, on pages of their own:
	code := Rnd(int64(Segtext.Vaddr+Segtext.Length), *FlagRound)
	out.Write64(uint64(code))
	out.Write64(uint64(max(code, Rnd(int64(Segrodata.Vaddr+Segrodata.Length), *FlagRound))))
}

// The file's version, that of Go: major.minor.patch
func zappVersion() uint32 {
	var v [3]uint32
	i := 0
	for _, c := range buildcfg.Version {
		switch {
		case '0' <= c && c <= '9':
			v[i] = v[i]*10 + uint32(c-'0')
		case c == '.' && i < 2:
			i++
		case c == 'g' || c == 'o':
		default:
			return v[0]<<24 | v[1]<<16 | v[2]<<8
		}
	}
	return v[0]<<24 | v[1]<<16 | v[2]<<8
}
