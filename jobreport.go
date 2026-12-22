package main

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"
)

const (
	// maxReportLog caps the log sent to the app with a failed job. The end explains the failure.
	maxReportLog = 128 << 10
	maxCause     = 240
	hidden       = "[hidden]"
)

var unreachable = regexp.MustCompile(`ECONNREFUSED|ENOTFOUND|EAI_AGAIN|ETIMEDOUT|EHOSTUNREACH|ENETUNREACH`)

var ansiCodes = regexp.MustCompile(`\x1b\[[0-9;?]*[ -/]*[@-~]`)

// jobSecrets returns values that must not leave the worker in a failure report. The signer prints the
// full command when a tool fails, which can include the service key and signing passwords.
func jobSecrets(workDir string, params map[string]string) []string {
	values := []string{*authKey}
	for name, value := range params {
		if !strings.HasSuffix(name, "_URL") {
			values = append(values, value)
		}
	}
	for _, name := range []string{"cert_pass.txt", "account_name.txt", "account_pass.txt"} {
		if data, err := os.ReadFile(filepath.Join(workDir, name)); err == nil {
			values = append(values, string(data))
		}
	}
	return values
}

func redact(text string, values []string) string {
	var all []string
	for _, value := range values {
		escaped := strings.ReplaceAll(value, `\`, `\\`)
		all = append(all, value, strings.TrimSpace(value),
			strings.ReplaceAll(escaped, "\n", `\n`),
			strings.ReplaceAll(strings.ReplaceAll(escaped, "\n", `\n`), `'`, `\'`))
	}
	// Longer values first, so a value contained in another one can't leave part of it behind.
	slices.SortFunc(all, func(a, b string) int { return len(b) - len(a) })
	for _, value := range slices.Compact(all) {
		switch {
		case value == "":
		case len(value) < 4:
			// A very short password would match ordinary text, so only hide it as a quoted argument.
			text = strings.ReplaceAll(text, "'"+value+"'", "'"+hidden+"'")
		default:
			text = strings.ReplaceAll(text, value, hidden)
		}
	}
	return text
}

// jobReport explains a failed job in one line and returns the end of its log, both safe to display.
func jobReport(run *runLog, jobErr error, secrets []string) (cause, log string) {
	log = ansiCodes.ReplaceAllString(run.String(), "")
	log = strings.ToValidUTF8(strings.ReplaceAll(log, "\r\n", "\n"), "")
	log = strings.Map(func(r rune) rune {
		if r == '\r' {
			return '\n'
		}
		// NEL is a line break to the app, which reads one event per line.
		if (r < ' ' && r != '\n' && r != '\t') || r == '\u0085' {
			return -1
		}
		return r
	}, log)
	log = redact(log, secrets)

	if errors.Is(jobErr, context.DeadlineExceeded) {
		cause = "The job took too long and was stopped"
	} else if cause = failureCause(log); cause == "" {
		cause = redact(jobErr.Error(), secrets)
	}
	cause = strings.TrimSuffix(strings.Join(strings.Fields(cause), " "), ", aborting.")
	if runes := []rune(cause); len(runes) > maxCause {
		cause = string(runes[:maxCause-1]) + "…"
	}
	if len(log) > maxReportLog {
		log = log[len(log)-maxReportLog:]
		if _, rest, found := strings.Cut(log, "\n"); found {
			log = rest
		}
		log = "[Earlier output not shown]\n" + strings.ToValidUTF8(log, "")
	}
	return cause, log
}

// failureCause finds the signer's own explanation. The signer prints a Python traceback, then cleans up,
// which can fail in turn. The first error is the one that matters.
func failureCause(log string) string {
	lines := strings.Split(log, "\n")
	cause, first := "", 0
	for i := 0; i < len(lines); i++ {
		if !strings.HasPrefix(lines[i], "Traceback (most recent call last)") {
			continue
		}
		if cause != "" && !directCause(lines[:i]) {
			break
		}
		if cause == "" {
			first = i
		}
		for i++; i < len(lines); i++ {
			if lines[i] != "" && lines[i][0] != ' ' && lines[i][0] != '\t' {
				cause = lines[i]
				break
			}
		}
	}
	if cause == "" {
		return lastLine(log, false)
	}
	if cause = cleanCause(cause); cause != "" {
		return cause
	}
	// The transfer tools print straight to the log, just before the traceback.
	printed := lastLine(strings.Join(lines[max(0, first-20):first], "\n"), true)
	printed = strings.TrimPrefix(printed, "Error: ")
	switch {
	case unreachable.MatchString(printed):
		return "This Mac could not reach SignTools. Check server_url in signer-cfg.yml (" + printed + ")"
	case strings.Contains(strings.ToLower(printed), "error"):
		return printed
	}
	return "A signing tool failed without explaining why"
}

func directCause(before []string) bool {
	for i := len(before) - 1; i >= 0; i-- {
		if strings.TrimSpace(before[i]) != "" {
			return strings.HasPrefix(before[i], "The above exception was the direct cause")
		}
	}
	return false
}

// cleanCause drops Python's wrapping. When the signer reports a tool's output, it keeps the tool's error,
// or returns nothing if the tool's output wasn't captured.
func cleanCause(line string) string {
	line = strings.TrimPrefix(line, "Exception: ")
	start := strings.Index(line, "{'")
	if start < 0 {
		return strings.TrimSpace(line)
	}
	prefix := strings.TrimSpace(line[:start])
	for _, name := range []string{"stderr", "stdout", "message"} {
		if text := lastLine(pythonValue(line[start:], name), true); text != "" {
			return strings.TrimSpace(prefix + " " + text)
		}
	}
	return strings.TrimRight(prefix, ": ")
}

// pythonValue reads one string or bytes value from a printed Python dictionary.
func pythonValue(dict, name string) string {
	_, rest, found := strings.Cut(dict, "'"+name+"': ")
	rest = strings.TrimPrefix(rest, "b")
	if !found || rest == "" || (rest[0] != '\'' && rest[0] != '"') {
		return ""
	}
	quote := rest[0]
	var out strings.Builder
	for i := 1; i < len(rest) && rest[i] != quote; i++ {
		if rest[i] != '\\' || i+1 == len(rest) {
			out.WriteByte(rest[i])
			continue
		}
		i++
		switch rest[i] {
		case 'n', 'r':
			out.WriteByte('\n')
		case 't':
			out.WriteByte(' ')
		case 'x':
			if i+2 < len(rest) {
				if value, err := strconv.ParseUint(rest[i+1:i+3], 16, 8); err == nil {
					out.WriteByte(byte(value))
				}
				i += 2
			}
		default:
			out.WriteByte(rest[i])
		}
	}
	return ansiCodes.ReplaceAllString(strings.ToValidUTF8(out.String(), ""), "")
}

// lastLine returns the last line with words in it, preferring one that mentions an error.
func lastLine(text string, preferError bool) string {
	last := ""
	for _, line := range slices.Backward(strings.Split(text, "\n")) {
		line = strings.TrimSpace(line)
		if !strings.ContainsFunc(line, func(r rune) bool { return r >= 'A' && r <= 'z' || r > 127 }) {
			continue
		}
		if !preferError || strings.Contains(strings.ToLower(line), "error") {
			return line
		}
		if last == "" {
			last = line
		}
	}
	return last
}
