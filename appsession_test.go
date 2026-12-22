package main

import (
	"encoding/json"
	"io"
	"net/http/httptest"
	"os"
	"testing"
	"time"

	"github.com/labstack/echo/v4"
)

func TestContactReporterLimitsRepeats(t *testing.T) {
	read, write, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	stdout := os.Stdout
	os.Stdout = write
	defer func() { os.Stdout = stdout }()

	e := echo.New()
	handler := contactReporter(time.Hour)(func(echo.Context) error { return nil })
	for _, address := range []string{"192.0.2.5:1", "192.0.2.5:2", "[2001:db8::1]:3"} {
		request := httptest.NewRequest("GET", "/status", nil)
		request.RemoteAddr = address
		if err := handler(e.NewContext(request, httptest.NewRecorder())); err != nil {
			t.Fatal(err)
		}
	}
	_ = write.Close()

	var hosts []string
	for decoder := json.NewDecoder(read); ; {
		var event struct{ Event, Detail string }
		if err := decoder.Decode(&event); err == io.EOF {
			break
		} else if err != nil {
			t.Fatal(err)
		}
		if event.Event != "contact" {
			t.Fatalf("unexpected event %q", event.Event)
		}
		hosts = append(hosts, event.Detail)
	}
	if len(hosts) != 2 || hosts[0] != "192.0.2.5" || hosts[1] != "2001:db8::1" {
		t.Fatalf("reported %q", hosts)
	}
}
