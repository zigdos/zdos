// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package os

import (
	"io"
)

// Auxiliary information if the File describes a directory: none, the
// position is ZDOS's.
type dirInfo struct{}

func (d *dirInfo) close() {}

func (f *File) readdir(n int, mode readdirMode) (names []string, dirents []DirEntry, infos []FileInfo, err error) {
	want := n
	if want <= 0 {
		want = -1
	}
	for count := 0; count != want; count++ {
		fs := new(fileStat)
		name, errno := f.pfd.ReadDirEntry(&fs.sys)
		if errno != nil {
			return names, dirents, infos, &PathError{Op: "readdir", Path: f.name, Err: errno}
		}
		if name == "" {
			if n > 0 && count == 0 {
				return nil, nil, nil, io.EOF
			}
			break
		}
		fillFileStatFromSys(fs, name)
		switch mode {
		case readdirName:
			names = append(names, name)
		case readdirDirEntry:
			dirents = append(dirents, &unixDirent{parent: f.name, name: name, typ: fs.mode.Type(), info: fs})
		default:
			infos = append(infos, fs)
		}
	}
	return names, dirents, infos, nil
}
