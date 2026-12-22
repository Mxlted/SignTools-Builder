package main

import (
	"context"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"syscall"
	"testing"
	"time"
)

// Stopping the builder or quitting the app closes this same pipe. Even
// tools that ignore an interrupt must have exited before the next session.
func TestOwnerDisconnectStopsSigningDescendants(t *testing.T) {
	input, owner, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	defer input.Close()
	defer owner.Close()
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	if _, err := owner.WriteString("session-test-key\n"); err != nil {
		t.Fatal(err)
	}
	if key, err := readSessionKey(input, func(string) {}, cancel); err != nil || key != "session-test-key" {
		t.Fatalf("session handshake failed: %v", err)
	}

	dir := t.TempDir()
	cmd := exec.CommandContext(ctx, "/bin/sh", "-c", `trap '' INT
		/bin/sleep 60 </dev/null >/dev/null 2>&1 &
		echo "$!" > child.pid
		wait`)
	cmd.Dir = dir
	finished := make(chan error, 1)
	go func() { finished <- runAppJob(ctx, ctx, cmd) }()
	var child int
	for deadline := time.Now().Add(5 * time.Second); time.Now().Before(deadline); {
		pid, _ := os.ReadFile(filepath.Join(dir, "child.pid"))
		if len(pid) > 1 {
			child, _ = strconv.Atoi(string(pid[:len(pid)-1]))
			if child > 0 {
				break
			}
		}
		time.Sleep(10 * time.Millisecond)
	}
	if child <= 0 {
		t.Fatal("signer did not start its child")
	}
	if err := owner.Close(); err != nil {
		t.Fatal(err)
	}
	select {
	case err := <-finished:
		if !errors.Is(err, context.Canceled) {
			t.Fatalf("signer returned %v", err)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("signer did not exit after owner disconnected")
	}
	for deadline := time.Now().Add(time.Second); time.Now().Before(deadline); {
		if errors.Is(syscall.Kill(child, 0), syscall.ESRCH) {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatal("signing child survived the GUI")
}
