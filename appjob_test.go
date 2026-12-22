package main

import (
	"archive/zip"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestJobAppName(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "unsigned.ipa")
	if name := jobAppName(dir); name != "" {
		t.Fatalf("missing archive named %q", name)
	}
	file, err := os.Create(path)
	if err != nil {
		t.Fatal(err)
	}
	archive := zip.NewWriter(file)
	for _, name := range []string{"iTunesMetadata.plist", "Payload/", "Payload/Sample\nApp.app/", "Payload/Sample\nApp.app/Info.plist"} {
		if _, err := archive.Create(name); err != nil {
			t.Fatal(err)
		}
	}
	if err := archive.Close(); err != nil {
		t.Fatal(err)
	}
	_ = file.Close()
	if name := jobAppName(dir); name != "Sample App" {
		t.Fatalf("archive named %q", name)
	}

	custom := filepath.Join(dir, "bundle_name.txt")
	_ = os.WriteFile(custom, []byte(strings.Repeat("é", 80)), 0o600)
	if name := jobAppName(dir); len([]rune(name)) != 60 {
		t.Fatalf("custom name not used or shortened: %q", name)
	}
	// A partly downloaded archive isn't readable yet.
	if err := os.Truncate(path, 40); err != nil {
		t.Fatal(err)
	}
	if name := jobAppName(dir); name != "" {
		t.Fatalf("partial archive named %q", name)
	}
}

func TestCancelOnlyNamedJob(t *testing.T) {
	cancelled := 0
	setRunningJob("current", func() { cancelled++ })
	defer setRunningJob("", nil)
	for _, line := range []string{"", "cancel ", "cancel previous", "stop current"} {
		handleCommand(line)
	}
	if cancelled != 0 {
		t.Fatal("another command cancelled the job")
	}
	if handleCommand("cancel current"); cancelled != 1 {
		t.Fatal("job was not cancelled")
	}
}
