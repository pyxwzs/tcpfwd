package main

import (
	"context"
	"io"
	"log"
	"net"
	"sync"
	"sync/atomic"
	"time"
)

type Stats struct {
	Conns    int64 `json:"conns"`
	Active   int64 `json:"active"`
	BytesIn  int64 `json:"bytes_in"`
	BytesOut int64 `json:"bytes_out"`
}

type Runner struct {
	cancel context.CancelFunc
	stats  *Stats
}

type Manager struct {
	mu      sync.Mutex
	runners map[string]*Runner
}

func NewManager() *Manager {
	return &Manager{runners: map[string]*Runner{}}
}

func (m *Manager) Stats(id string) Stats {
	m.mu.Lock()
	defer m.mu.Unlock()
	if r, ok := m.runners[id]; ok && r.stats != nil {
		return Stats{
			Conns:    atomic.LoadInt64(&r.stats.Conns),
			Active:   atomic.LoadInt64(&r.stats.Active),
			BytesIn:  atomic.LoadInt64(&r.stats.BytesIn),
			BytesOut: atomic.LoadInt64(&r.stats.BytesOut),
		}
	}
	return Stats{}
}

func (m *Manager) IsRunning(id string) bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	_, ok := m.runners[id]
	return ok
}

func (m *Manager) Start(rule Rule) error {
	m.Stop(rule.ID)

	ctx, cancel := context.WithCancel(context.Background())
	stats := &Stats{}
	runner := &Runner{cancel: cancel, stats: stats}

	m.mu.Lock()
	m.runners[rule.ID] = runner
	m.mu.Unlock()

	var err error
	switch rule.Protocol {
	case "udp":
		err = m.listenUDP(ctx, rule, stats)
	default:
		err = m.listenTCP(ctx, rule, stats)
	}
	if err != nil {
		m.Stop(rule.ID)
		return err
	}
	return nil
}

func (m *Manager) Stop(id string) {
	m.mu.Lock()
	r, ok := m.runners[id]
	if ok {
		delete(m.runners, id)
	}
	m.mu.Unlock()
	if ok {
		r.cancel()
	}
}

func (m *Manager) StopAll() {
	m.mu.Lock()
	ids := make([]string, 0, len(m.runners))
	for id := range m.runners {
		ids = append(ids, id)
	}
	m.mu.Unlock()
	for _, id := range ids {
		m.Stop(id)
	}
}

func (m *Manager) listenTCP(ctx context.Context, rule Rule, stats *Stats) error {
	ln, err := net.Listen("tcp", rule.Listen)
	if err != nil {
		return err
	}
	go func() {
		<-ctx.Done()
		_ = ln.Close()
	}()
	go func() {
		log.Printf("[tcp] %s listening %s -> %s", rule.Name, rule.Listen, rule.Target)
		for {
			conn, err := ln.Accept()
			if err != nil {
				select {
				case <-ctx.Done():
					return
				default:
					log.Printf("[tcp] accept error: %v", err)
					continue
				}
			}
			atomic.AddInt64(&stats.Conns, 1)
			atomic.AddInt64(&stats.Active, 1)
			go func(c net.Conn) {
				defer func() {
					_ = c.Close()
					atomic.AddInt64(&stats.Active, -1)
				}()
				remote, err := net.DialTimeout("tcp", rule.Target, 10*time.Second)
				if err != nil {
					log.Printf("[tcp] dial %s: %v", rule.Target, err)
					return
				}
				defer remote.Close()
				pipe(c, remote, stats)
			}(conn)
		}
	}()
	return nil
}

func closeWrite(c net.Conn) {
	if tc, ok := c.(*net.TCPConn); ok {
		_ = tc.CloseWrite()
	}
}

func pipe(a, b net.Conn, stats *Stats) {
	var wg sync.WaitGroup
	wg.Add(2)
	go func() {
		defer wg.Done()
		n, _ := io.Copy(b, a)
		atomic.AddInt64(&stats.BytesIn, n)
		closeWrite(b)
	}()
	go func() {
		defer wg.Done()
		n, _ := io.Copy(a, b)
		atomic.AddInt64(&stats.BytesOut, n)
		closeWrite(a)
	}()
	wg.Wait()
}

type udpSession struct {
	remote net.Conn
	last   time.Time
}

func (m *Manager) listenUDP(ctx context.Context, rule Rule, stats *Stats) error {
	pc, err := net.ListenPacket("udp", rule.Listen)
	if err != nil {
		return err
	}
	go func() {
		<-ctx.Done()
		_ = pc.Close()
	}()

	sessions := sync.Map{}
	go func() {
		ticker := time.NewTicker(30 * time.Second)
		defer ticker.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case <-ticker.C:
				now := time.Now()
				sessions.Range(func(k, v any) bool {
					s := v.(*udpSession)
					if now.Sub(s.last) > 60*time.Second {
						_ = s.remote.Close()
						sessions.Delete(k)
						atomic.AddInt64(&stats.Active, -1)
					}
					return true
				})
			}
		}
	}()

	go func() {
		log.Printf("[udp] %s listening %s -> %s", rule.Name, rule.Listen, rule.Target)
		buf := make([]byte, 65535)
		for {
			n, addr, err := pc.ReadFrom(buf)
			if err != nil {
				select {
				case <-ctx.Done():
					return
				default:
					continue
				}
			}
			key := addr.String()
			var sess *udpSession
			if v, ok := sessions.Load(key); ok {
				sess = v.(*udpSession)
			} else {
				remote, err := net.Dial("udp", rule.Target)
				if err != nil {
					log.Printf("[udp] dial %s: %v", rule.Target, err)
					continue
				}
				sess = &udpSession{remote: remote, last: time.Now()}
				sessions.Store(key, sess)
				atomic.AddInt64(&stats.Conns, 1)
				atomic.AddInt64(&stats.Active, 1)
				go func(clientAddr net.Addr, s *udpSession) {
					rbuf := make([]byte, 65535)
					for {
						_ = s.remote.SetReadDeadline(time.Now().Add(60 * time.Second))
						rn, err := s.remote.Read(rbuf)
						if err != nil {
							sessions.Delete(clientAddr.String())
							_ = s.remote.Close()
							atomic.AddInt64(&stats.Active, -1)
							return
						}
						s.last = time.Now()
						wn, _ := pc.WriteTo(rbuf[:rn], clientAddr)
						atomic.AddInt64(&stats.BytesOut, int64(wn))
					}
				}(addr, sess)
			}
			sess.last = time.Now()
			wn, _ := sess.remote.Write(buf[:n])
			atomic.AddInt64(&stats.BytesIn, int64(wn))
		}
	}()
	return nil
}
