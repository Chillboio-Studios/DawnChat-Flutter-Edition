// dawnchat-updater is the standalone desktop update applier.
//
// It exists because the previous implementation generated shell/PowerShell
// scripts as strings and executed them; that class of implementation cannot
// be validated and destroyed user files in production. Every operation here
// is real Go code with hard validation gates:
//
//   - it NEVER recursively deletes anything except the validated staging dir
//   - applying an update is an overwrite-copy of payload files only; extra
//     files in the install tree are left untouched
//   - every path is validated before use and every step is logged
//
// Invocation: dawnchat-updater -job <job.json>
// The launching app writes the job file, starts us detached, and exits.
package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"path/filepath"
	"time"
)

type Job struct {
	PID          int    `json:"pid"`
	InstallDir   string `json:"install_dir"`
	PayloadDir   string `json:"payload_dir"`
	StagingDir   string `json:"staging_dir"`
	ExePath      string `json:"exe_path"`
	AppImagePath string `json:"appimage_path,omitempty"`
}

type logger struct{ f *os.File }

func (l *logger) log(format string, args ...interface{}) {
	line := fmt.Sprintf(format, args...)
	if l.f != nil {
		fmt.Fprintf(l.f, "%s %s\n", time.Now().UTC().Format(time.RFC3339), line)
		l.f.Sync()
	}
}

func fatal(l *logger, format string, args ...interface{}) {
	l.log("FATAL: "+format, args...)
	closeLog(l)
	os.Exit(1)
}

func main() {
	jobPath := flag.String("job", "", "path to the update job JSON file")
	flag.Parse()
	if *jobPath == "" {
		fmt.Fprintln(os.Stderr, "usage: dawnchat-updater -job <job.json>")
		os.Exit(2)
	}

	raw, err := os.ReadFile(*jobPath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "cannot read job file: %v\n", err)
		os.Exit(2)
	}
	var job Job
	if err := json.Unmarshal(raw, &job); err != nil {
		fmt.Fprintf(os.Stderr, "cannot parse job file: %v\n", err)
		os.Exit(2)
	}

	// Log next to the job file so postmortems survive even when nothing else does.
	logPath := filepath.Join(filepath.Dir(*jobPath), "updater.log")
	lf, _ := os.OpenFile(logPath, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0644)
	l := &logger{f: lf}
	// NOTE: the log lives inside the staging dir. It must be closed before
	// cleanup or Windows cannot delete the tree — there is no defer-close for
	// that reason; closeLog is called explicitly ahead of cleanupStaging.

	l.log("updater starting (job %s)", *jobPath)
	l.log("pid=%d install=%q payload=%q staging=%q exe=%q appimage=%q",
		job.PID, job.InstallDir, job.PayloadDir, job.StagingDir, job.ExePath, job.AppImagePath)

	if err := validateJob(&job); err != nil {
		fatal(l, "validation refused the update: %v", err)
	}
	l.log("validation passed")

	waitForProcessExit(l, job.PID, 60*time.Second)

	if job.AppImagePath != "" {
		err = applyAppImage(l, &job)
	} else {
		err = applyTree(l, &job)
	}
	if err != nil {
		fatal(l, "apply failed: %v", err)
	}
	l.log("apply completed")

	relaunch(l, job.ExePath)

	l.log("updater finished; cleaning staging")
	closeLog(l)
	if err := cleanupStaging(l, job.StagingDir); err != nil {
		// The staging tree remains — leave the explanation inside it.
		note := filepath.Join(job.StagingDir, "updater-cleanup-failed.txt")
		os.WriteFile(note, []byte(err.Error()), 0644)
	}
}

func closeLog(l *logger) {
	if l.f != nil {
		l.f.Close()
		l.f = nil
	}
}
