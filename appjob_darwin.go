package main

import (
	"context"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"syscall"
	"time"
)

func prepareAppSession() {
	// The GUI's output pipe can disappear before the input watcher sees EOF.
	signal.Ignore(syscall.SIGPIPE)
}

func runAppJob(session, ctx context.Context, cmd *exec.Cmd) error {
	tempDir, err := os.MkdirTemp(cmd.Dir, ".tmp-")
	if err != nil {
		return err
	}
	cmd.Env = append(cmd.Env, "TMPDIR="+tempDir)
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	cmd.Cancel = nil // Interrupt the whole signing process group below.
	if err := cmd.Start(); err != nil {
		return err
	}
	group := -cmd.Process.Pid
	finished := make(chan error, 1)
	go func() { finished <- cmd.Wait() }()
	select {
	case err := <-finished:
		_ = syscall.Kill(group, syscall.SIGKILL) // Reap any surviving tools.
		return err
	case <-ctx.Done():
		// Let sign.py run its finally block, including temporary keychain cleanup.
		_ = syscall.Kill(group, syscall.SIGINT)
		// It also tells SignTools the job failed, so allow time for that unless the app is waiting to quit.
		select {
		case err := <-finished:
			finished <- err
		case <-session.Done():
			select {
			case err := <-finished:
				finished <- err
			case <-time.After(2 * time.Second):
			}
		case <-time.After(10 * time.Second):
		}
		_ = syscall.Kill(group, syscall.SIGKILL)
		<-finished
		// A forced interruption can preempt the signer's cleanup. Only its
		// job-local temporary keychains belong to this session.
		keychains, _ := filepath.Glob(filepath.Join(cmd.Dir, "ios-signer-*.keychain-db"))
		for _, keychain := range keychains {
			if info, err := os.Lstat(keychain); err == nil && info.Mode().IsRegular() {
				cleanup, cancel := context.WithTimeout(context.Background(), time.Second)
				_ = exec.CommandContext(cleanup, "/usr/bin/security", "delete-keychain", keychain).Run()
				cancel()
			}
		}
		return ctx.Err()
	}
}
