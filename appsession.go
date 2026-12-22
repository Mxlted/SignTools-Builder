package main

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/labstack/echo/v4"
)

var appSession = flag.Bool("app-session", false, "Read the key from stdin and stop when the owning app closes stdin")

// The app holds the write end of this pipe for its entire session. macOS closes
// it even on Force Quit. The key never needs to appear in process arguments.
func readSessionKey(input io.Reader, command func(string), cancel context.CancelFunc) (string, error) {
	reader := bufio.NewReader(input)
	key, err := reader.ReadString('\n')
	if err != nil {
		return "", fmt.Errorf("read session key: %w", err)
	}
	go func() {
		defer cancel()
		for {
			line, err := reader.ReadString('\n')
			if err != nil {
				return
			}
			command(strings.TrimSuffix(line, "\n"))
		}
	}()
	return strings.TrimSuffix(key, "\n"), nil
}

func sendEvent(event, detail string) { sendReport(event, detail, "") }

func sendReport(event, detail, log string) {
	_ = json.NewEncoder(os.Stdout).Encode(struct {
		Event  string `json:"event"`
		Detail string `json:"detail,omitempty"`
		Log    string `json:"log,omitempty"`
	}{event, detail, log})
}

// contactReporter tells the app which host reached the builder with the right key, at most once per
// interval for the same host. SignTools connects when it starts and before every job.
func contactReporter(interval time.Duration) echo.MiddlewareFunc {
	var mu sync.Mutex
	var lastHost string
	var lastSent time.Time
	return func(next echo.HandlerFunc) echo.HandlerFunc {
		return func(c echo.Context) error {
			host, _, err := net.SplitHostPort(c.Request().RemoteAddr)
			if err != nil {
				host = c.Request().RemoteAddr
			}
			mu.Lock()
			if host != lastHost || time.Since(lastSent) >= interval {
				lastHost, lastSent = host, time.Now()
				sendEvent("contact", host)
			}
			mu.Unlock()
			return next(c)
		}
	}
}

// Sample and publish under the same lock so concurrent triggers cannot send
// an older queue depth after the worker has already drained the queue.
func queueReporter(jobs <-chan struct{}) func() {
	if !*appSession {
		return func() {}
	}
	var mu sync.Mutex
	previous := 0
	return func() {
		mu.Lock()
		defer mu.Unlock()
		if depth := len(jobs); depth != previous {
			previous = depth
			sendEvent("queue", strconv.Itoa(depth))
		}
	}
}

func serveAppSession(ctx context.Context, address string, handler http.Handler) error {
	if ctx.Err() != nil {
		return nil
	}
	listener, err := net.Listen("tcp", address)
	if err != nil {
		return err
	}
	server := &http.Server{Handler: handler, BaseContext: func(net.Listener) context.Context { return ctx }}
	go func() {
		<-ctx.Done()
		_ = server.Close()
	}()
	sendEvent("ready", listener.Addr().String())
	err = server.Serve(listener)
	if errors.Is(err, http.ErrServerClosed) {
		return nil
	}
	return err
}
