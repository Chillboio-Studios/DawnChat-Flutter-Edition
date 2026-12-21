package main

import (
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
)

// validateJob is the hard gate that makes the previous incident impossible:
// every path is proven sane before a single byte is copied or deleted.
// The job carries only pid/exe/asset/staging — the install layout is derived
// here in Go, so a caller cannot talk the helper into targeting an arbitrary
// directory.
func validateJob(job *Job) error {
	if job.PID <= 0 {
		return fmt.Errorf("invalid pid %d", job.PID)
	}

	// --- staging: must live inside the OS temp tree with our prefix, or
	// cleanup must refuse to delete it later.
	staging, err := cleanAbs(job.StagingDir)
	if err != nil {
		return fmt.Errorf("staging dir: %w", err)
	}
	job.StagingDir = staging
	tmp, err := cleanAbs(os.TempDir())
	if err != nil {
		return fmt.Errorf("temp dir: %w", err)
	}
	if !withinDir(tmp, staging) {
		return fmt.Errorf("staging dir %q is not inside the OS temp dir %q", staging, tmp)
	}
	if !strings.HasPrefix(filepath.Base(staging), "dawnchat-update-") {
		return fmt.Errorf("staging dir %q does not have the expected prefix", staging)
	}

	// --- asset: must exist, be a regular file, and live inside staging.
	asset, err := cleanAbs(job.AssetPath)
	if err != nil {
		return fmt.Errorf("asset path: %w", err)
	}
	job.AssetPath = asset
	if !withinDir(staging, asset) {
		return fmt.Errorf("asset %q is not inside staging dir %q", asset, staging)
	}
	if st, err := os.Stat(asset); err != nil || !st.Mode().IsRegular() {
		return fmt.Errorf("asset %q does not exist or is not a regular file", asset)
	}

	// --- exe/install layout derivation.
	if err := deriveInstallLayout(job); err != nil {
		return err
	}

	// The install dir must exist and be a real directory.
	if st, err := os.Stat(job.InstallDir); err != nil || !st.IsDir() {
		return fmt.Errorf("install dir %q does not exist or is not a directory", job.InstallDir)
	}

	if job.AppImagePath != "" {
		// AppImage updates replace a single file in place — never sibling files
		// in the parent directory — so shared folders like ~/Downloads,
		// ~/Desktop, ~/Documents, or $HOME are legitimate locations.
		if depthBelowRoot(job.AppImagePath) < 2 {
			return fmt.Errorf("appimage path %q is too shallow", job.AppImagePath)
		}
		if st, err := os.Stat(job.AppImagePath); err != nil || !st.Mode().IsRegular() {
			return fmt.Errorf("appimage %q does not exist or is not a regular file", job.AppImagePath)
		}
		return nil
	}

	// Depth gate: refuse anything at or above two segments below the volume
	// root. This rules out drive roots, filesystem roots, and profile roots —
	// the shape of every catastrophic outcome.
	if depthBelowRoot(job.InstallDir) < 2 {
		return fmt.Errorf("install dir %q is too shallow to be an application directory", job.InstallDir)
	}

	// Home/profile gate: the install dir must not BE the user's home or its
	// direct children that are shared spaces (Desktop, Documents, Downloads).
	if home, err := os.UserHomeDir(); err == nil {
		if canonical, err := cleanAbs(home); err == nil {
			home = canonical
		} else {
			home = filepath.Clean(home)
		}
		if strings.EqualFold(job.InstallDir, home) {
			return fmt.Errorf("install dir is the user home directory")
		}
		for _, shared := range []string{"Desktop", "Documents", "Downloads", "desktop", "documents", "downloads"} {
			if strings.EqualFold(job.InstallDir, filepath.Join(home, shared)) {
				return fmt.Errorf("install dir is the shared %q folder — refusing to treat it as an app directory", shared)
			}
		}
	}

	// The exe must exist — proof the install dir is really the application
	// install and not some lookalike path.
	if _, err := os.Stat(job.ExePath); err != nil {
		return fmt.Errorf("exe %q does not exist — %q may not be the real install dir", job.ExePath, job.InstallDir)
	}

	return nil
}

// deriveInstallLayout computes the install dir and canonical exe path from
// the job's exe_path. Three layouts exist:
//
//   - Windows / Linux binary: exe is a file directly inside the install dir.
//   - Linux AppImage: the exe IS the install artifact — a single file
//     replaced wholesale (job.AppImagePath set, install dir = its parent).
//   - macOS: exe is <App>.app/Contents/MacOS/<bin>; the install dir is the
//     .app bundle itself so the overlay happens bundle-to-bundle.
func deriveInstallLayout(job *Job) error {
	exe, err := cleanAbs(job.ExePath)
	if err != nil {
		return fmt.Errorf("exe path: %w", err)
	}
	job.ExePath = exe

	if job.AppImagePath != "" {
		appimg, err := cleanAbs(job.AppImagePath)
		if err != nil {
			return fmt.Errorf("appimage path: %w", err)
		}
		job.AppImagePath = appimg
		job.InstallDir = filepath.Dir(appimg)
		job.ExePath = appimg
		return nil
	}

	if bundle := macAppBundle(exe); bundle != "" {
		job.InstallDir = bundle
		return nil
	}

	job.InstallDir = filepath.Dir(exe)
	return nil
}

// macAppBundle returns the enclosing <Name>.app path for an executable at
// <App>.app/Contents/MacOS/<bin>, or "" when the path has no such shape.
func macAppBundle(exe string) string {
	p := filepath.ToSlash(exe)
	idx := strings.Index(p, ".app/Contents/MacOS/")
	if idx < 0 {
		return ""
	}
	if runtime.GOOS != "darwin" {
		// On real macOS the shape check above is sufficient. Cross-platform
		// (i.e. tests running on Windows/Linux) a user directory could in
		// theory contain ".app/Contents/MacOS/" by coincidence — accepting
		// the shape anyway is still safe there because the remainder of the
		// validation gates apply to the derived bundle path either way.
	}
	return filepath.FromSlash(p[:idx+len(".app")])
}

// validatePayload runs after extraction: the payload must exist, live inside
// staging, and not overlap the install tree. On macOS the real overlay unit
// is the .app bundle inside the extraction root.
func validatePayload(job *Job) error {
	payload, err := cleanAbs(job.PayloadDir)
	if err != nil {
		return fmt.Errorf("payload dir: %w", err)
	}
	job.PayloadDir = payload

	if st, err := os.Stat(payload); err != nil || !st.IsDir() {
		return fmt.Errorf("payload dir %q does not exist", payload)
	}
	if !withinDir(job.StagingDir, payload) {
		return fmt.Errorf("payload dir %q is not inside staging dir %q", payload, job.StagingDir)
	}

	// Install and payload must not overlap in either direction.
	if withinDir(job.InstallDir, payload) || withinDir(payload, job.InstallDir) || strings.EqualFold(job.InstallDir, payload) {
		return fmt.Errorf("install dir and payload dir overlap")
	}

	// macOS: locate the .app bundle exactly the way the Dart side used to —
	// the bundle matching the live install's name first, then any *.app dir.
	if strings.HasSuffix(job.InstallDir, ".app") {
		bundleName := filepath.Base(job.InstallDir)
		staged := filepath.Join(payload, bundleName)
		if st, err := os.Stat(staged); err == nil && st.IsDir() {
			job.PayloadDir = staged
			return nil
		}
		entries, err := os.ReadDir(payload)
		if err != nil {
			return fmt.Errorf("reading payload root: %w", err)
		}
		for _, e := range entries {
			if e.IsDir() && strings.HasSuffix(e.Name(), ".app") {
				job.PayloadDir = filepath.Join(payload, e.Name())
				return nil
			}
		}
		return fmt.Errorf("no .app bundle found in the update payload")
	}

	return nil
}

// cleanAbs canonicalizes a path for comparison: absolute, cleaned, symlink-
// resolved when possible.
func cleanAbs(p string) (string, error) {
	if p == "" {
		return "", fmt.Errorf("empty path")
	}
	abs, err := filepath.Abs(p)
	if err != nil {
		return "", err
	}
	abs = filepath.Clean(abs)
	if resolved, err := filepath.EvalSymlinks(abs); err == nil {
		abs = resolved
	}
	return abs, nil
}

// withinDir reports whether child is inside parent (strictly — not equal).
func withinDir(parent, child string) bool {
	rel, err := filepath.Rel(parent, child)
	if err != nil {
		return false
	}
	if rel == "." || rel == ".." || strings.HasPrefix(rel, ".."+string(filepath.Separator)) {
		return false
	}
	return true
}

// depthBelowRoot counts path segments below the volume/filesystem root.
func depthBelowRoot(p string) int {
	vol := filepath.VolumeName(p)
	rest := strings.TrimPrefix(p, vol)
	rest = strings.Trim(rest, string(filepath.Separator))
	if rest == "" {
		return 0
	}
	depth := 0
	for _, seg := range strings.Split(rest, string(filepath.Separator)) {
		if seg != "" && seg != "." {
			depth++
		}
	}
	return depth
}

func cleanupStaging(l *logger, staging string) error {
	// Re-validate immediately before deleting: the ONLY recursive delete in
	// this program must never be aimed at anything but a validated staging
	// tree inside the OS temp dir.
	tmp, err := cleanAbs(os.TempDir())
	if err != nil {
		return fmt.Errorf("refusing cleanup: temp dir: %w", err)
	}
	clean, err := cleanAbs(staging)
	if err != nil {
		return fmt.Errorf("refusing cleanup: staging dir: %w", err)
	}
	if !withinDir(tmp, clean) {
		return fmt.Errorf("refusing cleanup: %q is not inside temp %q", clean, tmp)
	}
	if !strings.HasPrefix(filepath.Base(clean), "dawnchat-update-") {
		return fmt.Errorf("refusing cleanup: %q lacks the staging prefix", clean)
	}
	return os.RemoveAll(clean)
}
