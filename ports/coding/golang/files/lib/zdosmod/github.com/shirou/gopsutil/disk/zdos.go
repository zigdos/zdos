// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

//go:build zdos

package disk

import (
	"errors"
	"path/filepath"
	"strings"
	"syscall"
)

func zdosPartitions() (list []PartitionStat, err error) {
	for _, d := range syscall.Drives() {
		list = append(list, PartitionStat{Device: d.Letter, Mountpoint: d.Letter + `\`, Fstype: d.FileSystem})
	}
	return list, nil
}

func zdosUsage(path string) (*UsageStat, error) {
	full, err := filepath.Abs(path)
	if err != nil {
		return nil, err
	}
	for _, d := range syscall.Drives() {
		if strings.EqualFold(d.Letter, filepath.VolumeName(full)) {
			used := d.Size - d.Free
			return &UsageStat{Path: path, Fstype: d.FileSystem, Total: d.Size, Free: d.Free, Used: used,
				UsedPercent: float64(used) / float64(max(d.Size, 1)) * 100}, nil
		}
	}
	return nil, errors.New("no such drive: " + path)
}
