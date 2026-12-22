// Copyright 2011 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package os

import "internal/filepathlite"

const (
	PathSeparator     = '\\' // OS-specific path separator
	PathListSeparator = ';'  // OS-specific path list separator
)

// IsPathSeparator reports whether c is a directory separator character.
func IsPathSeparator(c uint8) bool {
	// NOTE: ZDOS accepts / as path separator.
	return c == '\\' || c == '/'
}

// splitPath returns the base name and parent directory.
func splitPath(path string) (string, string) {
	if path == "" {
		return ".", "."
	}

	// The first prefixlen bytes are part of the parent directory.
	// The prefix consists of the volume name (if any) and the first \ (if significant).
	prefixlen := filepathlite.VolumeNameLen(path)
	if len(path) > prefixlen && IsPathSeparator(path[prefixlen]) {
		if prefixlen == 0 {
			// This is a path relative to the current volume, like \foo.
			// Include the initial \ in the prefix.
			prefixlen = 1
		} else if path[prefixlen-1] == ':' {
			// This is an absolute path on a named drive, like c:\foo.
			// Include the initial \ in the prefix.
			prefixlen++
		}
	}

	i := len(path) - 1

	// Remove trailing slashes.
	for i >= prefixlen && IsPathSeparator(path[i]) {
		i--
	}
	path = path[:i+1]

	// Find the last path separator. The basename is what follows.
	for i >= prefixlen && !IsPathSeparator(path[i]) {
		i--
	}
	basename := path[i+1:]
	if basename == "" {
		basename = "."
	}

	// Remove trailing slashes. The remainder is dirname.
	for i >= prefixlen && IsPathSeparator(path[i]) {
		i--
	}
	dirname := path[:i+1]
	if dirname == "" {
		dirname = "."
	}

	return dirname, basename
}
