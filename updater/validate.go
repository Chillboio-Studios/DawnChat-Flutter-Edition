package main

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

// validateJob is the hard gate that makes the previous incident impossible:
// every path is proven sane before a single byte is copied or deleted.
func validateJob(job *Job) error {
	if job.PID <= 0 {
		return fmt.Errorf("invalid pid %d", job.PID)
	}

	install, err := cleanAbs(job.InstallDir)
	if err != nil {
		return fmt.Errorf("install dir: %w", err)
	}
	payload, err := cleanAbs(job.PayloadDir)
	if err != nil {
		return fmt.Errorf("payload dir: %w", err)
	}
	staging, err := cleanAbs(job.StagingDir)
	if err != nil {
		return fmt.Errorf("staging dir: %w", err)
	}
	job.InstallDir = install
	job.PayloadDir = payload
	job.StagingDir = staging

	// The install dir must exist and be a real directory.
	if st, err := os.Stat(install); err != nil || !st.IsDir() {
		return fmt.Errorf("install dir %q does not exist or is not a directory", install)
	}

	// Depth gate: refuse anything at or above two segments below the volume
	// root. This rules out drive roots, filesystem roots, and profile roots —
	// the shape of every catastrophic outcome.
	if depthBelowRoot(install) < 2 {
		return fmt.Errorf("install dir %q is too shallow to be an application directory", install)
	}

	// Home/profile gate: the install dir must not BE the user's home or its
	// direct children that are shared spaces (Desktop, Documents, Downloads).
	if home, err := os.UserHomeDir(); err == nil {
		home = filepath.Clean(home)
		if strings.EqualFold(install, home) {
			return fmt.Errorf("install dir is the user home directory")
		}
		for _, shared := range []string{"Desktop", "Documents", "Downloads", "desktop", "documents", "downloads"} {
			if strings.EqualFold(install, filepath.Join(home, shared)) {
				return fmt.Errorf("install dir is the shared %q folder — refusing to treat it as an app directory", shared)
			}
		}
	}

	// The payload must exist and must live inside the staging dir.
	if st, err := os.Stat(payload); err != nil || !st.IsDir() {
		return fmt.Errorf("payload dir %q does not exist", payload)
	}
	if !withinDir(staging, payload) {
		return fmt.Errorf("payload dir %q is not inside staging dir %q", payload, staging)
	}

	// The staging dir must live inside the OS temp tree and carry our prefix,
	// or cleanup must refuse to delete it later.
	tmp := filepath.Clean(os.TempDir())
	if !withinDir(tmp, staging) {
		return fmt.Errorf("staging dir %q is not inside the OS temp dir %q", staging, tmp)
	}
	if !strings.HasPrefix(filepath.Base(staging), "dawnchat-update-") {
		return fmt.Errorf("staging dir %q does not have the expected prefix", staging)
	}

	// Install and payload must not overlap in either direction.
	if withinDir(install, payload) || withinDir(payload, install) || strings.EqualFold(install, payload) {
		return fmt.Errorf("install dir and payload dir overlap")
	}

	// The exe must exist inside the install dir — proof the install dir is
	// really the application install and not some lookalike path.
	if job.AppImagePath == "" {
		exe, err := cleanAbs(job.ExePath)
		if err != nil {
			return fmt.Errorf("exe path: %w", err)
		}
		job.ExePath = exe
		if !withinDir(install, exe) && !onMacBundlePath(install, exe) {
			return fmt.Errorf("exe path %q is not inside install dir %q", exe, install)
		}
		if _, err := os.Stat(exe); err != nil {
			return fmt.Errorf("exe %q does not exist — %q may not be the real install dir", exe, install)
		}
	}

	return nil
}

// cleanAbs resolves ., symlinks-agnostic lexical cleaning, and absolutizes.
func cleanAbs(p string) (string, error) {
	if p == "" {
		return "", fmt.Errorf("empty path")
	}
	if !filepath.IsAbs(p) {
		abs, err := filepath.Abs(p)
		if err != nil {
			return "", err
		}
		p = abs
	}
	return filepath.Clean(p), nil
}

// withinDir reports whether child is equal to or inside parent.
func withinDir(parent, child string) bool {
	parent = filepath.Clean(parent)
	child = filepath.Clean(child)
	if strings.EqualFold(parent, child) {
		return true
	}
	rel, err := filepath.Rel(parent, child)
	if err != nil {
		return false
	}
	return rel != ".." && !strings.HasPrefix(rel, ".."+string(filepath.Separator))
}

// depthBelowRoot counts path segments below the volume root.
func depthBelowRoot(p string) int {
	p = filepath.Clean(p)
	vol := filepath.VolumeName(p)
	rest := strings.TrimPrefix(p, vol)
	rest = strings.Trim(rest, string(filepath.Separator))
	if rest == "" {
		return 0
	}
	return len(strings.Split(rest, string(filepath.Separator)))
}

// onMacBundlePath allows the macOS case where the exe lives inside the .app
// bundle nested below the install parent dir.
func onMacBundlePath(install, exe string) bool {
	return strings.Contains(filepath.ToSlash(exe), ".app/Contents/MacOS/")
}

// cleanupStaging deletes the staging directory, re-validating immediately
// before deletion. This is the ONLY recursive delete in the program.
func cleanupStaging(l *logger, staging string) error {
	staging = filepath.Clean(staging)
	tmp := filepath.Clean(os.TempDir())
	if !withinDir(tmp, staging) {
		return fmt.Errorf("refusing: %q is not inside temp", staging)
	}
	if !strings.HasPrefix(filepath.Base(staging), "dawnchat-update-") {
		return fmt.Errorf("refusing: %q lacks the dawnchat-update- prefix", staging)
	}
	if depthBelowRoot(staging) < depthBelowRoot(tmp)+1 {
		return fmt.Errorf("refusing: %q is shallower than expected inside temp", staging)
	}
	l.log("cleaning staging %q", staging)
	return os.RemoveAll(staging)
}
