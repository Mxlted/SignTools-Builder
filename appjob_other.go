//go:build !darwin

package main

import (
	"context"
	"os/exec"
)

func prepareAppSession() {}

func runAppJob(_ context.Context, cmd *exec.Cmd) error { return cmd.Run() }
