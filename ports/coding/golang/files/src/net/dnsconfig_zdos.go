// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package net

import (
	"syscall"
	"time"
)

// The DNS servers of ZDOS's interfaces (SYSTEM.CFG, DHCP)
func dnsReadConfig(ignoredFilename string) *dnsConfig {
	conf := &dnsConfig{ndots: 1, timeout: 5 * time.Second, attempts: 2}
	for i := 0; ; i++ {
		n, ok := syscall.GetNetInterface(i)
		if !ok {
			break
		}
	servers:
		for _, a := range n.DNS {
			if a == [4]byte{} {
				continue
			}
			s := JoinHostPort(IP(a[:]).String(), "53")
			for _, old := range conf.servers {
				if old == s {
					continue servers
				}
			}
			conf.servers = append(conf.servers, s)
		}
	}
	if len(conf.servers) == 0 {
		conf.servers = defaultNS
	}
	return conf
}
