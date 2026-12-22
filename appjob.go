package main

import (
	"archive/zip"
	"context"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
	"unicode"
)

// runningJob lets the app cancel one job without stopping the builder. Naming the job keeps a late
// request from cancelling the next one.
var runningJob struct {
	sync.Mutex
	id     string
	cancel context.CancelFunc
}

func setRunningJob(id string, cancel context.CancelFunc) {
	runningJob.Lock()
	defer runningJob.Unlock()
	runningJob.id, runningJob.cancel = id, cancel
}

// handleCommand runs a line the app wrote after the session key.
func handleCommand(line string) {
	id, found := strings.CutPrefix(line, "cancel ")
	if !found {
		return
	}
	runningJob.Lock()
	defer runningJob.Unlock()
	if id != "" && id == runningJob.id {
		runningJob.cancel()
	}
}

// reportAppName tells the app what is being signed once the signer has downloaded it. The returned
// function makes a last attempt, for jobs that finish quickly, and must run before the files are removed.
func reportAppName(workDir string, interval time.Duration) (finish func()) {
	stop, done := make(chan struct{}), make(chan struct{})
	go func() {
		defer close(done)
		ticker := time.NewTicker(interval)
		defer ticker.Stop()
		for last := false; ; {
			if name := jobAppName(workDir); name != "" {
				sendEvent("jobApp", name)
				return
			}
			if last {
				return
			}
			select {
			case <-stop:
				last = true
			case <-ticker.C:
			}
		}
	}()
	return func() {
		close(stop)
		<-done
	}
}

// jobAppName returns the name chosen in SignTools, or the name of the app bundle. An archive that is
// still downloading has no directory yet and can't be opened.
func jobAppName(workDir string) string {
	archive, err := zip.OpenReader(filepath.Join(workDir, "unsigned.ipa"))
	if err != nil {
		return ""
	}
	defer archive.Close()
	if name, err := os.ReadFile(filepath.Join(workDir, "bundle_name.txt")); err == nil {
		if name := displayName(string(name)); name != "" {
			return name
		}
	}
	for _, file := range archive.File {
		parts := strings.Split(file.Name, "/")
		if len(parts) > 2 && parts[0] == "Payload" && strings.HasSuffix(parts[1], ".app") {
			return displayName(strings.TrimSuffix(parts[1], ".app"))
		}
	}
	return ""
}

func displayName(name string) string {
	name = strings.Map(func(r rune) rune {
		if !unicode.IsPrint(r) {
			return ' '
		}
		return r
	}, strings.ToValidUTF8(name, ""))
	name = strings.Join(strings.Fields(name), " ")
	if runes := []rune(name); len(runes) > 60 {
		name = string(runes[:59]) + "…"
	}
	return name
}
