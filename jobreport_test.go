package main

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"testing"
)

const signerTraceback = "Creating keychain...\nTraceback (most recent call last):\n  File \"sign.py\", line 1290, in <module>\n    run()\n"

func TestFailureCause(t *testing.T) {
	chained := "Traceback (most recent call last):\n  File \"sign.py\", line 45\nsubprocess.CalledProcessError: Command '['curl']' returned non-zero exit status 22.\n" +
		"\nThe above exception was the direct cause of the following exception:\n\nTraceback (most recent call last):\n  File \"sign.py\", line 50\n"
	for name, test := range map[string]struct{ log, want string }{
		"plain": {signerTraceback + "Exception: Code signing certificate 'Apple Development: A' expired on Dec  1 2026 GMT, aborting.\nCleaning up...\n",
			"Code signing certificate 'Apple Development: A' expired on Dec  1 2026 GMT, aborting."},
		"cleanup also fails": {signerTraceback + "Exception: No valid code signing certificate found, aborting.\nCleaning up...\nTraceback (most recent call last):\n  File \"x\"\nException: {'stdout': '', 'stderr': 'security: keychain error'}\n",
			"No valid code signing certificate found, aborting."},
		"tool output": {chained + `Exception: {'stdout': '', 'stderr': '  % Total\n  0     0\ncurl: (22) The requested URL returned error: 404'}` + "\n",
			"curl: (22) The requested URL returned error: 404"},
		"apple login": {signerTraceback + `Exception: Error logging in: {'error_code': 1, 'stdout': b'', 'stderr': b"\x1b[31mInvalid username and password. Can't log in\x1b[0m\n"}` + "\n",
			"Error logging in: Invalid username and password. Can't log in"},
		"silent tool": {signerTraceback + "Exception: {'stdout': '', 'stderr': ''}\n", "A signing tool failed without explaining why"},
		"service unreachable": {"Downloading job files...\nError: connect ECONNREFUSED 192.0.2.5:8080\n    at TCPConnectWrap\n  code: 'ECONNREFUSED',\n}\n" + chained + "Exception: {'stdout': '', 'stderr': ''}\n",
			"This Mac could not reach SignTools. Check server_url in signer-cfg.yml (connect ECONNREFUSED 192.0.2.5:8080)"},
		"other error":  {signerTraceback + "FileNotFoundError: [Errno 2] No such file or directory: 'fastlane'\n", "FileNotFoundError: [Errno 2] No such file or directory: 'fastlane'"},
		"no traceback": {"xcode-select: note: No developer tools were found.\n\n", "xcode-select: note: No developer tools were found."},
		"cut off":      {"Traceback (most recent call last):\n  File", ""},
	} {
		if got := failureCause(test.log); name != "cut off" && got != test.want {
			t.Errorf("%s: got %q, want %q", name, got, test.want)
		}
	}
}

func TestJobReportHidesSecrets(t *testing.T) {
	run := newRunLog()
	secrets := []string{"service-key-123", `it's\odd`, "ab", "person@example.com\n", ""}
	fmt.Fprint(run, `Command '['curl', 'Authorization: Bearer service-key-123', 'it\'s\\odd', '-P', 'ab', 'person@example.com\n']' about`+"\nit's\\odd\n")
	fmt.Fprint(run, signerTraceback+"Exception: login failed for person@example.com\n")
	cause, log := jobReport(run, errors.New("exit status 1"), secrets)
	for _, text := range []string{"service-key-123", "odd", "'ab'", "person@"} {
		if strings.Contains(log+cause, text) {
			t.Errorf("report still contains %q:\n%s\n%s", text, cause, log)
		}
	}
	if !strings.Contains(log, "about") || cause != "login failed for [hidden]" {
		t.Errorf("report lost ordinary text: %q\n%s", cause, log)
	}
}

func TestJobReportBounds(t *testing.T) {
	run := newRunLog()
	fmt.Fprint(run, strings.Repeat("é filler\u0085\x1b[31m\r\n", maxReportLog/4), "Exception text ", strings.Repeat("ö", 500))
	cause, log := jobReport(run, errors.New("exit status 1"), nil)
	if len([]rune(cause)) != maxCause || len(log) > maxReportLog+64 {
		t.Fatalf("cause has %d runes, log %d bytes", len([]rune(cause)), len(log))
	}
	if strings.ContainsAny(log, "\u0085\x1b\r") || !strings.HasPrefix(log, "[Earlier output not shown]\né") {
		t.Fatalf("log not cleaned: %q", log[:80])
	}
	run = newRunLog()
	fmt.Fprint(run, signerTraceback, "Exception: Certificate expired on Dec  1 2026 GMT, aborting.\n")
	if cause, _ = jobReport(run, errors.New("exit status 1"), nil); cause != "Certificate expired on Dec 1 2026 GMT" {
		t.Fatalf("cause not tidied: %q", cause)
	}
	cause, _ = jobReport(run, fmt.Errorf("sign script: %w", context.DeadlineExceeded), nil)
	if cause != "The job took too long and was stopped" {
		t.Fatalf("timeout reported as %q", cause)
	}
}
