package main

import (
	"crypto/ed25519"
	"crypto/rand"
	"net"

	"github.com/pkg/sftp"
	"golang.org/x/crypto/ssh"
)

func signer() (ssh.Signer, error) {
	_, k, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		return nil, err
	}
	return ssh.NewSignerFromKey(k)
}

func serveSFTP(l net.Listener, key ssh.Signer) {
	c, err := l.Accept()
	if err != nil {
		return
	}
	conf := &ssh.ServerConfig{PasswordCallback: func(ssh.ConnMetadata, []byte) (*ssh.Permissions, error) { return nil, nil }}
	conf.AddHostKey(key)
	_, chans, reqs, err := ssh.NewServerConn(c, conf)
	if err != nil {
		return
	}
	go ssh.DiscardRequests(reqs)
	for n := range chans {
		ch, rs, err := n.Accept()
		if err != nil {
			return
		}
		go func() {
			for r := range rs {
				r.Reply(r.Type == "subsystem", nil)
			}
		}()
		s, err := sftp.NewServer(ch)
		if err == nil {
			go func() { s.Serve(); ch.Close() }()
		}
	}
}
