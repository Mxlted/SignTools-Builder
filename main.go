package main

import (
	"context"
	"crypto/subtle"
	"flag"
	"fmt"
	"io"
	"log"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync/atomic"
	"time"

	"github.com/google/uuid"
	"github.com/labstack/echo/v4"
	"github.com/labstack/echo/v4/middleware"
	dirCopy "github.com/otiai10/copy"
	"github.com/pkg/errors"
)

var secrets atomic.Value

var authKey = flag.String("key", "", "Auth key the web service must use to talk to this server")

// lastRun is the most recent sign job's *runLog, shown by /status.
var lastRun atomic.Pointer[runLog]

func main() {
	if err := mainE(); err != nil {
		if *appSession {
			sendEvent("error", err.Error())
		} else {
			log.Println(err)
		}
		os.Exit(1)
	}
}

func mainE() error {
	host := flag.String("host", "", "Listen host, empty for all")
	port := flag.Uint64("port", 8090, "Listen port")
	signFilesDir := flag.String("files", "", "Path to directory whose files "+
		"will be included in each sign job. Should at least contain a signer script 'sign.py'")
	jobTimeout := flag.Uint64("timeout", 15, "Job timeout in minutes")
	entrypoint := flag.String("entrypoint", "sign.py", "Entrypoint script to run when signing")
	flag.Parse()

	session, cancelSession := context.WithCancel(context.Background())
	defer cancelSession()
	if *appSession {
		prepareAppSession()
		key, err := readSessionKey(os.Stdin, handleCommand, cancelSession)
		if err != nil {
			return err
		}
		*authKey = key
	}

	if *signFilesDir == "" || *authKey == "" {
		flag.Usage()
		return errors.New("missing argument(s)")
	}

	if stat, err := os.Stat(*signFilesDir); err != nil {
		return errors.WithMessage(err, "stat sign files dir")
	} else if !stat.IsDir() {
		return errors.New("sign files dir not a directory")
	}
	if len(strings.TrimSpace(*authKey)) < 8 {
		return errors.New("auth key must be at least 8 characters long")
	}

	jobChan := make(chan struct{}, 1000)
	reportQueue := queueReporter(jobChan)
	var activeJobs atomic.Int32
	workerDone := make(chan struct{})
	go func() {
		defer close(workerDone)
		for {
			select {
			case <-session.Done():
				return
			case <-jobChan:
			}
			if session.Err() != nil {
				return
			}
			activeJobs.Store(1)
			reportQueue()
			runJob(session, time.Duration(*jobTimeout)*time.Minute, *signFilesDir, *entrypoint)
			activeJobs.Store(0)
		}
	}()
	defer func() {
		cancelSession()
		<-workerDone
	}()

	e := echo.New()
	e.HideBanner = true
	if !*appSession {
		e.Use(middleware.Logger())
	}

	// every route needs the key, which only the web service has, to keep the attack surface minimal
	e.Use(middleware.KeyAuth(func(s string, c echo.Context) (bool, error) {
		return subtle.ConstantTimeCompare([]byte(s), []byte(*authKey)) == 1, nil
	}))
	if *appSession {
		e.Use(contactReporter(time.Minute))
	}

	e.GET("/status", func(c echo.Context) error {
		res := c.Response()
		res.Header().Set(echo.HeaderContentType, echo.MIMETextPlainCharsetUTF8)
		res.Header().Set("Cache-Control", "no-store")
		res.WriteHeader(200)
		fmt.Fprintf(res, "Pending jobs: %d\nActive jobs: %d\n\n", len(jobChan), activeJobs.Load())
		run := lastRun.Load()
		if run == nil {
			fmt.Fprintln(res, "No jobs have run yet.")
			return nil
		}
		return run.follow(c.Request().Context(), res)
	})
	e.POST("/trigger", func(c echo.Context) error {
		select {
		case jobChan <- struct{}{}:
			reportQueue()
			return c.NoContent(200)
		default:
			return errors.New("job queue full")
		}
	})
	e.POST("/secrets", func(c echo.Context) error {
		bodyBytes, err := io.ReadAll(c.Request().Body)
		if err != nil {
			c.Response().WriteHeader(400)
			return err
		}
		params, err := url.ParseQuery(string(bodyBytes))
		if err != nil {
			c.Response().WriteHeader(400)
			return err
		}
		newSecrets := make(map[string]string, len(params))
		for key, val := range params {
			newSecrets[key] = val[0]
		}
		secrets.Store(newSecrets)
		return c.NoContent(200)
	})

	address := fmt.Sprintf("%s:%d", *host, *port)
	if *appSession {
		return serveAppSession(session, address, e)
	}
	return e.Start(address)
}

func runJob(session context.Context, timeout time.Duration, files, entrypoint string) {
	job, cancelJob := context.WithCancel(session)
	defer cancelJob()
	ctx, cancel := context.WithTimeout(job, timeout)
	defer cancel()
	run := newRunLog()
	lastRun.Store(run)
	id := uuid.NewString()
	if *appSession {
		setRunningJob(id, cancelJob)
		defer setRunningJob("", nil)
		sendEvent("jobStarted", id)
	} else {
		log.Println(id, "Running sign job")
	}
	hide, err := runSigner(session, ctx, files, entrypoint, run)
	run.finish(err)
	if *appSession {
		switch {
		case session.Err() != nil:
			// The owner is shutting down.
		case err != nil && job.Err() != nil:
			sendEvent("jobCancelled", "")
		case err != nil:
			cause, output := jobReport(run, err, hide)
			sendReport("jobFailed", cause, output)
		default:
			sendEvent("jobSucceeded", "")
		}
		return
	}
	if err != nil {
		log.Println(id, err)
		log.Println(id, "Sign job output:\n"+run.String())
	}
	log.Println(id, "Finished sign job")
}

func runSigner(session, ctx context.Context, files, entrypoint string, run *runLog) (hide []string, err error) {
	tempDir, err := os.MkdirTemp(".", "ios-signer")
	if err != nil {
		return hide, errors.WithMessage(err, "make temp dir")
	}
	defer os.RemoveAll(tempDir)
	workDir, err := filepath.Abs(tempDir)
	if err != nil {
		return hide, errors.WithMessage(err, "get sign job dir absolute path")
	}
	if err := dirCopy.Copy(files, workDir); err != nil {
		return hide, errors.WithMessage(err, "copy sign files")
	}
	cmd := exec.CommandContext(ctx, filepath.Join(workDir, entrypoint))
	cmd.Dir = workDir
	cmd.Env = os.Environ()
	currentSecrets, _ := secrets.Load().(map[string]string)
	for key, val := range currentSecrets {
		cmd.Env = append(cmd.Env, key+"="+val)
	}
	cmd.Env = append(cmd.Env, "PYTHONUNBUFFERED=1")
	cmd.Stdout = run
	cmd.Stderr = run
	if *appSession {
		finishName := reportAppName(workDir, 500*time.Millisecond)
		err = runAppJob(session, ctx, cmd)
		finishName()
	} else {
		err = cmd.Run()
	}
	if *appSession {
		// The job files hold signing passwords and are about to be removed.
		hide = jobSecrets(workDir, currentSecrets)
	}
	if err != nil && ctx.Err() == context.DeadlineExceeded {
		err = errors.WithMessage(err, "timed out")
	}
	return hide, errors.WithMessage(err, "sign script")
}
