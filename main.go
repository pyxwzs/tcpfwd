package main

import (
	"embed"
	"flag"
	"fmt"
	"io/fs"
	"log"
	"os"
	"os/signal"
	"path/filepath"
	"strings"
	"syscall"
)

//go:embed all:web
var webFS embed.FS

var version = "1.0.0"

func envOr(key, def string) string {
	if v := strings.TrimSpace(os.Getenv(key)); v != "" {
		return v
	}
	return def
}

func main() {
	defaultWeb := envOr("TCPFWD_WEB", ":8080")
	defaultData := envOr("TCPFWD_DATA", "rules.json")

	webAddr := flag.String("web", defaultWeb, "web ui listen address, e.g. :8080")
	data := flag.String("data", defaultData, "data file path (rules + password)")
	pass := flag.String("pass", "", "set password if not already set (for install)")
	showVer := flag.Bool("version", false, "print version")
	flag.Parse()

	if *showVer {
		fmt.Println("tcpfwd", version)
		return
	}

	// resolve relative data path against executable dir when installed
	dataPath := *data
	if !filepath.IsAbs(dataPath) {
		if exe, err := os.Executable(); err == nil {
			dir := filepath.Dir(exe)
			// only auto-join when running from install dir (conf sibling exists or tcpfwd.env)
			if _, err := os.Stat(filepath.Join(dir, "tcpfwd.env")); err == nil {
				dataPath = filepath.Join(dir, dataPath)
			}
		}
	}

	store := NewStore(dataPath)
	if *pass != "" && !store.HasPassword() {
		store.SetPassword(*pass)
		_ = store.Save()
		log.Println("password initialized")
	}

	mgr := NewManager()
	defer mgr.StopAll()

	for _, r := range store.List() {
		if !r.Enabled {
			continue
		}
		if err := mgr.Start(r); err != nil {
			log.Printf("start %s failed: %v", r.Name, err)
			r.Enabled = false
			store.Upsert(r)
		}
	}
	_ = store.Save()

	static, err := fs.Sub(webFS, "web")
	if err != nil {
		log.Fatal(err)
	}
	web := NewWebServer(store, mgr, static)

	addr := *webAddr
	if !strings.Contains(addr, ":") {
		addr = ":" + addr
	}

	go func() {
		log.Printf("web ui listening on %s  data=%s", addr, dataPath)
		if err := web.Serve(addr); err != nil {
			log.Fatal(err)
		}
	}()

	ch := make(chan os.Signal, 1)
	signal.Notify(ch, syscall.SIGINT, syscall.SIGTERM)
	<-ch
	log.Println("shutting down...")
}
