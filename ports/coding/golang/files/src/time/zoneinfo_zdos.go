// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package time

import "syscall"

var platformZoneSources = []string{}

// ZDOS has no time zones: its clock is taken for UTC, and is the local time.
func initLocal() {
	localLoc.name = "UTC"
	if tz, ok := syscall.Getenv("TZ"); ok && tz != "" && tz != "UTC" {
		if z, err := loadLocation(tz, platformZoneSources); err == nil {
			localLoc = *z
			localLoc.name = "Local"
		}
	}
}
