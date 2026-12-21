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
	AssetPath    string `json:"asset_path"`
	StagingDir   string `json:"staging_dir"`
	ExePath      string `json:"exe_path"`
	AppImagePath string `json:"appimage_path,omitempty"`

	// PayloadDir is never read from the job file: the helper derives it as
	// <staging>/extracted after extracting the asset itself. Trusting a
	// caller-supplied payload path is unnecessary attack surface.
	PayloadDir string `json:"-"`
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
	l.log("pid=%d install=%q asset=%q staging=%q exe=%q appimage=%q",
		job.PID, job.InstallDir, job.AssetPath, job.StagingDir, job.ExePath, job.AppImagePath)

	if err := validateJob(&job); err != nil {
		fatal(l, "validation refused the update: %v", err)
	}
	l.log("validation passed")

	// Extraction happens inside this binary — pure stdlib, no external tools.
	// Doing it here (rather than in the app) means no console-subsystem child
	// processes are ever spawned from the GUI app, and no shell of any kind
	// exists anywhere in the update chain.
	extracted := filepath.Join(job.StagingDir, "extracted")
	if err := os.MkdirAll(extracted, 0o755); err != nil {
		fatal(l, "cannot create extraction dir: %v", err)
	}
	if err := extractAsset(l, job.AssetPath, extracted); err != nil {
		fatal(l, "extraction failed: %v", err)
	}
	job.PayloadDir = extracted
	if err := validatePayload(&job); err != nil {
		fatal(l, "payload validation refused the update: %v", err)
	}
	l.log("extraction completed and validated")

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
