package main

import (
	"encoding/json"
	"os"
	"sync"
)

type Rule struct {
	ID       string `json:"id"`
	Name     string `json:"name"`
	Protocol string `json:"protocol"` // tcp | udp
	Listen   string `json:"listen"`   // :8080 or 0.0.0.0:8080
	Target   string `json:"target"`   // 1.2.3.4:80
	Enabled  bool   `json:"enabled"`
}

type Store struct {
	mu       sync.RWMutex
	path     string
	Password string `json:"password"`
	Rules    []Rule `json:"rules"`
}

func NewStore(path string) *Store {
	s := &Store{path: path, Rules: []Rule{}}
	_ = s.Load()
	return s
}

func (s *Store) Load() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	data, err := os.ReadFile(s.path)
	if err != nil {
		if os.IsNotExist(err) {
			return nil
		}
		return err
	}
	return json.Unmarshal(data, s)
}

func (s *Store) Save() error {
	s.mu.RLock()
	defer s.mu.RUnlock()
	data, err := json.MarshalIndent(s, "", "  ")
	if err != nil {
		return err
	}
	return os.WriteFile(s.path, data, 0644)
}

func (s *Store) GetPassword() string {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.Password
}

func (s *Store) SetPassword(pass string) {
	s.mu.Lock()
	s.Password = pass
	s.mu.Unlock()
}

func (s *Store) HasPassword() bool {
	return s.GetPassword() != ""
}

func (s *Store) List() []Rule {
	s.mu.RLock()
	defer s.mu.RUnlock()
	out := make([]Rule, len(s.Rules))
	copy(out, s.Rules)
	return out
}

func (s *Store) Get(id string) (Rule, bool) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	for _, r := range s.Rules {
		if r.ID == id {
			return r, true
		}
	}
	return Rule{}, false
}

func (s *Store) Upsert(rule Rule) {
	s.mu.Lock()
	defer s.mu.Unlock()
	for i, r := range s.Rules {
		if r.ID == rule.ID {
			s.Rules[i] = rule
			return
		}
	}
	s.Rules = append(s.Rules, rule)
}

func (s *Store) Delete(id string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	for i, r := range s.Rules {
		if r.ID == id {
			s.Rules = append(s.Rules[:i], s.Rules[i+1:]...)
			return true
		}
	}
	return false
}
