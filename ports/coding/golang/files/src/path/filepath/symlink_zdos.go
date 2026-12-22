// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package filepath

import (
	"os"
	"strings"
)

// ZDOS has no symbolic links: the path, cleaned, if there is such a file.
func evalSymlinks(path string) (string, error) {
	if path == "" {
		return "", nil
	}
	if _, err := os.Lstat(path); err != nil {
		return "", err
	}
	volume := VolumeName(path)
	return Clean(strings.ToUpper(volume) + path[len(volume):]), nil
}
