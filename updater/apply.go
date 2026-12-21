package main

import (
	"fmt"
	"io"
	"os"
	"path/filepath"
	"time"
)

// applyTree overlays the payload tree onto the install tree. It only ever
// creates or overwrites — it never deletes files that exist only in the
// install tree. There is deliberately no delete primitive here: a copy-only
// update cannot destroy user data by construction.
func applyTree(l *logger, job *Job, onProgress progressFunc) error {
	total := 0
	_ = filepath.Walk(job.PayloadDir, func(_ string, info os.FileInfo, err error) error {
		if err == nil && !info.IsDir() {
			total++
		}
		return nil
	})
	if onProgress != nil {
		onProgress(0, total)
	}

	var files, dirs int
	err := filepath.Walk(job.PayloadDir, func(src string, info os.FileInfo, walkErr error) error {
		if walkErr != nil {
			return walkErr
		}
		rel, err := filepath.Rel(job.PayloadDir, src)
		if err != nil {
			return err
		}
		if rel == "." {
			return nil
		}
		dst := filepath.Join(job.InstallDir, rel)

		// Never follow symlinks out of the payload tree.
		if info.Mode()&os.ModeSymlink != 0 {
			target, err := os.Readlink(src)
			if err != nil {
				return fmt.Errorf("readlink %q: %w", src, err)
			}
			if err := validateRelativeSymlink(job.InstallDir, dst, target); err != nil {
				return fmt.Errorf("refusing symlink %q: %w", rel, err)
			}
			// Replace existing symlink/file at dst if it is itself a symlink.
			if lst, err := os.Lstat(dst); err == nil && lst.Mode()&os.ModeSymlink != 0 {
				if err := os.Remove(dst); err != nil {
					return fmt.Errorf("replacing symlink %q: %w", dst, err)
				}
			}
			if _, err := os.Lstat(dst); err == nil {
				// Non-symlink exists at dst: skip rather than delete user data.
				l.log("skip symlink %q: non-symlink exists at destination", rel)
				return nil
			}
			if err := os.Symlink(target, dst); err != nil {
				return fmt.Errorf("symlink %q: %w", dst, err)
			}
			files++
			if onProgress != nil {
				onProgress(files, total)
			}
			return nil
		}

		if info.IsDir() {
			if err := os.MkdirAll(dst, 0755); err != nil {
				return fmt.Errorf("mkdir %q: %w", dst, err)
			}
			dirs++
			return nil
		}

		if err := copyFileWithRetry(src, dst, info.Mode()); err != nil {
			return fmt.Errorf("copy %q: %w", rel, err)
		}
		files++
		if onProgress != nil {
			onProgress(files, total)
		}
		return nil
	})
	if err != nil {
		return err
	}
	l.log("copied %d files in %d dirs from payload", files, dirs)
	return nil
}

// applyAppImage replaces a single AppImage file. Same overwrite-only rule.
func applyAppImage(l *logger, job *Job) error {
	src := filepath.Join(job.PayloadDir, "DawnChat.AppImage")
	if _, err := os.Stat(src); err != nil {
		// Tolerate the x86_64 suffixed asset name as a fallback.
		alt := filepath.Join(job.PayloadDir, "DawnChat-x86_64.AppImage")
		if _, err2 := os.Stat(alt); err2 == nil {
			src = alt
		} else {
			return fmt.Errorf("no AppImage payload found in %q", job.PayloadDir)
		}
	}
	dst, err := cleanAbs(job.AppImagePath)
	if err != nil {
		return fmt.Errorf("appimage path: %w", err)
	}
	if depthBelowRoot(dst) < 2 {
		return fmt.Errorf("appimage path %q is too shallow", dst)
	}
	if err := copyFileWithRetry(src, dst, 0755); err != nil {
		return err
	}
	l.log("appimage replaced at %q", dst)
	return nil
}

// copyFileWithRetry copies one file, retrying on transient failures (virus
// scanners and lazy file locks are the usual causes on Windows).
func copyFileWithRetry(src, dst string, mode os.FileMode) error {
	var lastErr error
	for attempt := 0; attempt < 5; attempt++ {
		if attempt > 0 {
			time.Sleep(time.Duration(attempt*500) * time.Millisecond)
		}
		lastErr = copyFile(src, dst, mode)
		if lastErr == nil {
			return nil
		}
	}
	return lastErr
}

func copyFile(src, dst string, mode os.FileMode) error {
	in, err := os.Open(src)
	if err != nil {
		return err
	}
	defer in.Close()

	if err := os.MkdirAll(filepath.Dir(dst), 0755); err != nil {
		return err
	}
	// Write to a sibling temp file first, then rename over the target. A
	// crashed copy can never leave a half-written executable in place.
	tmp := dst + ".updater-partial"
	out, err := os.OpenFile(tmp, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, mode)
	if err != nil {
		return err
	}
	if _, err := io.Copy(out, in); err != nil {
		out.Close()
		os.Remove(tmp)
		return err
	}
	if err := out.Close(); err != nil {
		os.Remove(tmp)
		return err
	}
	// Windows cannot rename over an existing file, so the old file is first
	// renamed aside — never deleted — and left as a *.updater-old artifact if
	// anything goes wrong.
	aside := dst + ".updater-old"
	os.Remove(aside) // stale artifact from a previous run; safe: our own suffix
	hadOld := false
	if _, err := os.Stat(dst); err == nil {
		if err := os.Rename(dst, aside); err != nil {
			// File likely locked — report so retry kicks in.
			return fmt.Errorf("cannot move aside existing file (in use?): %w", err)
		}
		hadOld = true
	}
	if err := os.Rename(tmp, dst); err != nil {
		if hadOld {
			os.Rename(aside, dst) // best-effort restore
		}
		os.Remove(tmp)
		return err
	}
	if hadOld {
		os.Remove(aside) // only ever removes our own .updater-old sibling
	}
	return nil
}

// writeFileAtomic writes a stream to dst using the same temp-then-rename
// discipline as copyFile: a crash mid-extraction never leaves a truncated
// file under its final name.
func writeFileAtomic(dst string, in io.Reader, mode os.FileMode) error {
	if mode == 0 {
		mode = 0o644
	}
	tmp := dst + ".updater-partial"
	out, err := os.OpenFile(tmp, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, mode)
	if err != nil {
		return err
	}
	if _, err := io.Copy(out, in); err != nil {
		out.Close()
		os.Remove(tmp)
		return err
	}
	if err := out.Close(); err != nil {
		os.Remove(tmp)
		return err
	}
	return os.Rename(tmp, dst)
}
