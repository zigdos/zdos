// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package syscall

import (
	"internal/runtime/zdos"
	"unsafe"
)

// ZDOS's network is TCP and UDP over IPv4.

const (
	AF_UNSPEC = 0
	AF_UNIX   = 1
	AF_INET   = 2
	AF_INET6  = 10

	SOCK_STREAM    = 1
	SOCK_DGRAM     = 2
	SOCK_RAW       = 3
	SOCK_SEQPACKET = 5

	IPPROTO_IP   = 0
	IPPROTO_ICMP = 1
	IPPROTO_IPV4 = 4
	IPPROTO_TCP  = 6
	IPPROTO_UDP  = 17
	IPPROTO_IPV6 = 41

	SOMAXCONN = 128

	SOL_SOCKET = 1

	// Options: ZDOS numbers; missing ones from 100:
	soNonblocking     = 1
	SO_REUSEADDR      = 2
	SO_KEEPALIVE      = 3
	SO_BROADCAST      = 4
	TCP_NODELAY       = 5
	IP_TTL            = 6
	SO_ERROR          = 9
	SO_TYPE           = 10
	SO_LINGER         = 100
	SO_RCVBUF         = 101
	SO_SNDBUF         = 102
	IPV6_V6ONLY       = 103
	IPV6_UNICAST_HOPS = 104

	SHUT_RD   = 0
	SHUT_WR   = 1
	SHUT_RDWR = 2

	MSG_PEEK = 1
)

type Sockaddr any

type SockaddrInet4 struct {
	Port int
	Addr [4]byte
}

type SockaddrInet6 struct {
	Port   int
	ZoneId uint32
	Addr   [16]byte
}

type SockaddrUnix struct {
	Name string
}

type Linger struct {
	Onoff  int32
	Linger int32
}

type IPMreq struct {
	Multiaddr [4]byte
	Interface [4]byte
}

type IPv6Mreq struct {
	Multiaddr [16]byte
	Interface uint32
}

type netAddress struct {
	addr [4]byte
	port uint16
	_    uint16
}

func toAddress(sa Sockaddr) (netAddress, error) {
	if a, ok := sa.(*SockaddrInet4); ok && a != nil {
		if a.Port < 0 || a.Port > 0xFFFF {
			return netAddress{}, EINVAL
		}
		return netAddress{addr: a.Addr, port: uint16(a.Port)}, nil
	}
	return netAddress{}, EAFNOSUPPORT
}

func (a *netAddress) sockaddr() Sockaddr {
	return &SockaddrInet4{Port: int(a.port), Addr: a.addr}
}

func Socket(family, sotype, proto int) (fd int, err error) {
	if family != AF_INET {
		return -1, EAFNOSUPPORT
	}
	if sotype&SOCK_NONBLOCK != 0 {
		if fd, err = Socket(family, sotype&^SOCK_NONBLOCK, proto); err == nil {
			err = SetNonblock(fd, true)
		}
		return
	}
	if sotype != SOCK_STREAM && sotype != SOCK_DGRAM {
		return -1, EPROTONOSUPPORT
	}
	r, e := call(zdos.NetApi.Socket, uintptr(sotype))
	if int32(r) < 0 {
		return -1, failure(e)
	}
	return newFD(r, socket, O_RDWR, "")
}

func Bind(fd int, sa Sockaddr) error {
	a, err := toAddress(sa)
	if err != nil {
		return err
	}
	return done(call(zdos.NetApi.Bind, handleOf(fd), uintptr(unsafe.Pointer(&a))))
}

func Listen(fd int, backlog int) error {
	return done(call(zdos.NetApi.Listen, handleOf(fd), uintptr(backlog)))
}

func Accept(fd int) (int, Sockaddr, error) {
	var a netAddress
	r, e := call(zdos.NetApi.Accept, handleOf(fd), uintptr(unsafe.Pointer(&a)))
	if int32(r) < 0 {
		return -1, nil, failure(e)
	}
	n, err := newFD(r, socket, O_RDWR, "")
	if err != nil {
		return -1, nil, err
	}
	return n, a.sockaddr(), nil
}

func Connect(fd int, sa Sockaddr) error {
	a, err := toAddress(sa)
	if err != nil {
		return err
	}
	if a.addr == [4]byte{} {
		a.addr = [4]byte{127, 0, 0, 1}
	}
	return done(call(zdos.NetApi.Connect, handleOf(fd), uintptr(unsafe.Pointer(&a))))
}

func Shutdown(fd int, how int) error {
	return done(call(zdos.NetApi.Shutdown, handleOf(fd), uintptr(how)))
}

func name(fd int, peer uintptr) (Sockaddr, error) {
	var a netAddress
	if err := done(call(zdos.NetApi.Address, handleOf(fd), peer, uintptr(unsafe.Pointer(&a)))); err != nil {
		return nil, err
	}
	return a.sockaddr(), nil
}

func Getsockname(fd int) (Sockaddr, error) { return name(fd, 0) }
func Getpeername(fd int) (Sockaddr, error) { return name(fd, 1) }

func Recvfrom(fd int, p []byte, flags int) (n int, from Sockaddr, err error) {
	var a netAddress
	n, err = count(call64(zdos.NetApi.RecvFrom, handleOf(fd), uintptr(buf(p)), uintptr(len(p)), uintptr(flags), uintptr(unsafe.Pointer(&a))))
	if err != nil {
		return -1, nil, err
	}
	return n, a.sockaddr(), nil
}

// No SIGPIPE: a broken connection is an error.
const noSignal = 4

// Sendto1 is Sendto telling how much was sent; to nil: the peer.
func Sendto1(fd int, p []byte, to Sockaddr) (int, error) {
	if to == nil {
		return count(call64(zdos.NetApi.Send, handleOf(fd), uintptr(buf(p)), uintptr(len(p)), noSignal))
	}
	a, err := toAddress(to)
	if err != nil {
		return -1, err
	}
	return count(call64(zdos.NetApi.SendTo, handleOf(fd), uintptr(buf(p)), uintptr(len(p)), noSignal, uintptr(unsafe.Pointer(&a))))
}

func Sendto(fd int, p []byte, flags int, to Sockaddr) error {
	_, err := Sendto1(fd, p, to)
	return err
}

func Recvmsg(fd int, p, oob []byte, flags int) (n, oobn, recvflags int, from Sockaddr, err error) {
	n, from, err = Recvfrom(fd, p, flags)
	return
}

func SendmsgN(fd int, p, oob []byte, to Sockaddr, flags int) (n int, err error) {
	if len(oob) > 0 {
		return -1, ENOTSUP
	}
	return Sendto1(fd, p, to)
}

func GetsockoptInt(fd, level, opt int) (value int, err error) {
	if opt >= 100 {
		return 0, ENOPROTOOPT
	}
	var v uint32
	err = done(call(zdos.NetApi.GetOption, handleOf(fd), uintptr(opt), uintptr(unsafe.Pointer(&v))))
	return int(v), err
}

func SetsockoptInt(fd, level, opt int, value int) error {
	switch opt {
	case SO_RCVBUF, SO_SNDBUF:
		return nil // advice: ZDOS sizes them itself
	}
	if opt >= 100 {
		return ENOPROTOOPT
	}
	return done(call(zdos.NetApi.SetOption, handleOf(fd), uintptr(opt), uintptr(uint32(value))))
}

func SetsockoptLinger(fd, level, opt int, l *Linger) error        { return ENOPROTOOPT }
func SetsockoptTimeval(fd, level, opt int, tv *Timeval) error     { return ENOPROTOOPT }
func SetsockoptByte(fd, level, opt int, value byte) error         { return ENOPROTOOPT }
func SetsockoptInet4Addr(fd, level, opt int, value [4]byte) error { return ENOPROTOOPT }
func SetsockoptIPMreq(fd, level, opt int, mreq *IPMreq) error     { return ENOPROTOOPT }
func SetsockoptIPv6Mreq(fd, level, opt int, mreq *IPv6Mreq) error { return ENOPROTOOPT }

// NetInterface is a ZDOS network interface (net.Interfaces, resolver).
type NetInterface struct {
	Flags      uint32 // 1: started, 2: link
	Lease      uint32
	MAC        [6]byte
	cardLen    uint8
	Number     uint8
	Address    [4]byte
	Netmask    [4]byte
	Gateway    [4]byte
	DNS        [8][4]byte
	DHCPServer [4]byte
	received   uint64
	sent       uint64
	card       [32]byte
}

// GetNetInterface gives the index-th interface.
func GetNetInterface(index int) (*NetInterface, bool) {
	n := new(NetInterface)
	r, _ := call(zdos.NetApi.Interface, uintptr(index), uintptr(unsafe.Pointer(n)))
	return n, uint8(r) != 0
}
