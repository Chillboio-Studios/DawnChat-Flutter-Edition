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

func fatal(l *logger, ui progressUI, logPath, format string, args ...interface{}) {
	msg := fmt.Sprintf(format, args...)
	l.log("FATAL: %s", msg)
	closeLog(l)
	if ui != nil {
		detail := msg
		if logPath != "" {
			detail = fmt.Sprintf("%s\n\nLog: %s", msg, logPath)
		}
		ui.ShowError("DawnChat Update Failed", detail)
	}
	os.Exit(1)
}

func main() {
	jobPath := flag.String("job", "", "path to the update job JSON file")
	noUI := flag.Bool("no-ui", false, "disable the native progress window")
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

	var ui progressUI = noopUI{}
	if !*noUI {
		ui = newProgressUI()
	}
	defer ui.Close()

	l.log("updater starting (job %s)", *jobPath)
	l.log("pid=%d install=%q asset=%q staging=%q exe=%q appimage=%q",
		job.PID, job.InstallDir, job.AssetPath, job.StagingDir, job.ExePath, job.AppImagePath)

	ui.SetStatus("Validating update...")
	ui.SetProgress(0, 0)
	if err := validateJob(&job); err != nil {
		fatal(l, ui, logPath, "validation refused the update: %v", err)
	}
	l.log("validation passed")

	// Extraction happens inside this binary — pure stdlib, no external tools.
	// Doing it here (rather than in the app) means no console-subsystem child
	// processes are ever spawned from the GUI app, and no shell of any kind
	// exists anywhere in the update chain.
	ui.SetStatus("Extracting update...")
	extracted := filepath.Join(job.StagingDir, "extracted")
	if err := os.MkdirAll(extracted, 0o755); err != nil {
		fatal(l, ui, logPath, "cannot create extraction dir: %v", err)
	}
	extractProgress := func(current, total int) {
		if total > 0 {
			ui.SetStatus(fmt.Sprintf("Extracting update (%d / %d)...", current, total))
			// Map extraction to 0..50% of overall progress.
			ui.SetProgress(current, total*2)
		} else if current > 0 {
			ui.SetStatus(fmt.Sprintf("Extracting update (%d files)...", current))
			ui.SetProgress(0, 0)
		}
	}
	if err := extractAsset(l, job.AssetPath, extracted, extractProgress); err != nil {
		fatal(l, ui, logPath, "extraction failed: %v", err)
	}
	job.PayloadDir = extracted
	if err := validatePayload(&job); err != nil {
		fatal(l, ui, logPath, "payload validation refused the update: %v", err)
	}
	l.log("extraction completed and validated")

	ui.SetStatus("Waiting for DawnChat to close...")
	ui.SetProgress(0, 0)
	waitForProcessExit(l, job.PID, 60*time.Second)

	ui.SetStatus("Installing update...")
	applyProgress := func(current, total int) {
		if total > 0 {
			ui.SetStatus(fmt.Sprintf("Installing files (%d / %d)...", current, total))
			// Map apply to 50..100% of overall progress.
			ui.SetProgress(total+current, total*2)
		}
	}
	if job.AppImagePath != "" {
		ui.SetProgress(1, 2)
		err = applyAppImage(l, &job)
		if err == nil {
			ui.SetProgress(2, 2)
		}
	} else {
		err = applyTree(l, &job, applyProgress)
	}
	if err != nil {
		fatal(l, ui, logPath, "apply failed: %v", err)
	}
	l.log("apply completed")

	ui.SetStatus("Relaunching DawnChat...")
	ui.SetProgress(1, 1)
	relaunch(l, job.ExePath)

	l.log("updater finished; cleaning staging")
	ui.Close()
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
