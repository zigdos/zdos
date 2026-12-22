// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package filepathlite

import (
	"internal/stringslite"
)

// ZDOS's paths are those of DOS: C:\DIR\FILE, / works too. Windows'
// \\server, \\?\ and reserved names don't exist.

const (
	Separator     = '\\' // OS-specific path separator
	ListSeparator = ';'  // OS-specific path list separator
)

func IsPathSeparator(c uint8) bool {
	return c == '\\' || c == '/'
}

func isLocal(path string) bool {
	if path == "" || IsPathSeparator(path[0]) || stringslite.IndexByte(path, ':') >= 0 || isNul(path) {
		return false
	}
	path = Clean(path)
	return path != ".." && !stringslite.HasPrefix(path, `..\`)
}

// NUL is the null device in every folder.
func isNul(path string) bool {
	i := len(path)
	for i > 0 && !IsPathSeparator(path[i-1]) {
		i--
	}
	p := path[i:]
	return len(p) == 3 && p[0]|32 == 'n' && p[1]|32 == 'u' && p[2]|32 == 'l'
}

func localize(path string) (string, error) {
	for i := 0; i < len(path); i++ {
		switch path[i] {
		case ':', '\\', 0:
			return "", errInvalidPath
		}
	}
	if isNul(path) {
		return "", errInvalidPath
	}
	return FromSlash(path), nil
}

// IsAbs reports whether the path is absolute.
func IsAbs(path string) bool {
	return len(path) > 2 && path[1] == ':' && IsPathSeparator(path[2])
}

func volumeNameLen(path string) int {
	if len(path) >= 2 && path[1] == ':' {
		return 2
	}
	return 0
}

// postClean keeps a relative path such as a/../c: from becoming c:.
func postClean(out *lazybuf) {
	if out.volLen != 0 || out.buf == nil {
		return
	}
	for _, c := range out.buf {
		if IsPathSeparator(c) {
			break
		}
		if c == ':' {
			out.prepend('.', Separator)
			return
		}
	}
}
