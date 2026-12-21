package main

// Pure-stdlib archive extraction for update payloads. Exists so no external
// utility (tar/unzip/anything) ever appears in the update chain: external
// tools are console-subsystem programs on Windows and flash a console window
// when spawned from the GUI app, and every additional process is another
// thing that can misinterpret paths. Supports .zip, .tar.gz/.tgz and the
// AppImage passthrough (no extraction — the file itself is the payload).
//
// Zip-slip protection is non-negotiable: entries that would escape the
// extraction root are rejected before any byte is written.

import (
	"archive/tar"
	"archive/zip"
	"compress/gzip"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
)

// progressFunc receives (current, total) counts; total <= 0 means indeterminate.
type progressFunc func(current, total int)

// extractAsset materializes the update payload into destDir and returns nil.
// The asset format is detected by extension, matching what CI publishes.
func extractAsset(l *logger, assetPath, destDir string, onProgress progressFunc) error {
	lower := strings.ToLower(assetPath)
	switch {
	case strings.HasSuffix(lower, ".appimage"):
		// No archive: the AppImage file is the payload. The apply step treats
		// it as a single-file replacement.
		target := filepath.Join(destDir, "DawnChat.AppImage")
		l.log("extract: appimage passthrough -> %s", target)
		if onProgress != nil {
			onProgress(0, 1)
		}
		if err := copyFile(assetPath, target, 0o755); err != nil {
			return err
		}
		if onProgress != nil {
			onProgress(1, 1)
		}
		return nil
	case strings.HasSuffix(lower, ".zip"):
		return extractZip(l, assetPath, destDir, onProgress)
	case strings.HasSuffix(lower, ".tar.gz"), strings.HasSuffix(lower, ".tgz"):
		return extractTarGz(l, assetPath, destDir, onProgress)
	default:
		return fmt.Errorf("unsupported asset format: %s", filepath.Base(assetPath))
	}
}

// safeJoin rejects archive entries that escape destDir (zip-slip). Returns
// the cleaned absolute target path or an error.
func safeJoin(destDir, entryName string) (string, error) {
	if strings.ContainsRune(entryName, '\x00') {
		return "", fmt.Errorf("archive entry contains null byte: %q", entryName)
	}
	// Archive entries always use forward slashes; convert to local separators.
	clean := filepath.Clean(filepath.FromSlash(entryName))
	if filepath.IsAbs(clean) || clean == ".." || strings.HasPrefix(clean, ".."+string(filepath.Separator)) {
		return "", fmt.Errorf("archive entry escapes extraction root: %q", entryName)
	}
	target := filepath.Join(destDir, clean)
	// filepath.Join already cleans; verify containment explicitly.
	rel, err := filepath.Rel(destDir, target)
	if err != nil || rel == ".." || strings.HasPrefix(rel, ".."+string(filepath.Separator)) {
		return "", fmt.Errorf("archive entry escapes extraction root: %q", entryName)
	}
	return target, nil
}

// validateRelativeSymlink verifies that a symlink at linkPath pointing to
// rawTarget is relative and resolves inside rootDir.
func validateRelativeSymlink(rootDir, linkPath, rawTarget string) error {
	if rawTarget == "" || strings.ContainsRune(rawTarget, '\x00') {
		return fmt.Errorf("invalid symlink target %q", rawTarget)
	}
	localTarget := filepath.FromSlash(rawTarget)
	if filepath.IsAbs(localTarget) {
		return fmt.Errorf("absolute symlink target refused: %q", rawTarget)
	}
	resolved := filepath.Clean(filepath.Join(filepath.Dir(linkPath), localTarget))
	rel, err := filepath.Rel(rootDir, resolved)
	if err != nil || rel == ".." || strings.HasPrefix(rel, ".."+string(filepath.Separator)) {
		return fmt.Errorf("symlink target escapes root: %q -> %q", linkPath, rawTarget)
	}
	return nil
}

func extractZip(l *logger, assetPath, destDir string, onProgress progressFunc) error {
	r, err := zip.OpenReader(assetPath)
	if err != nil {
		return fmt.Errorf("open zip: %w", err)
	}
	defer r.Close()

	total := 0
	for _, f := range r.File {
		if !f.FileInfo().IsDir() {
			total++
		}
	}
	if onProgress != nil {
		onProgress(0, total)
	}

	count := 0
	for _, f := range r.File {
		target, err := safeJoin(destDir, f.Name)
		if err != nil {
			return err
		}
		info := f.FileInfo()
		if info.IsDir() {
			if err := os.MkdirAll(target, 0o755); err != nil {
				return fmt.Errorf("mkdir %s: %w", target, err)
			}
			continue
		}
		if err := os.MkdirAll(filepath.Dir(target), 0o755); err != nil {
			return fmt.Errorf("mkdir parent of %s: %w", target, err)
		}
		if info.Mode()&os.ModeSymlink != 0 {
			rc, err := f.Open()
			if err != nil {
				return fmt.Errorf("open symlink entry %s: %w", f.Name, err)
			}
			raw, readErr := io.ReadAll(io.LimitReader(rc, 4096))
			rc.Close()
			if readErr != nil {
				return fmt.Errorf("read symlink entry %s: %w", f.Name, readErr)
			}
			linkTarget := string(raw)
			if err := validateRelativeSymlink(destDir, target, linkTarget); err != nil {
				return fmt.Errorf("refusing symlink entry %s: %w", f.Name, err)
			}
			os.Remove(target)
			if err := os.Symlink(linkTarget, target); err != nil {
				return fmt.Errorf("create symlink %s: %w", f.Name, err)
			}
			count++
			if onProgress != nil {
				onProgress(count, total)
			}
			continue
		}
		rc, err := f.Open()
		if err != nil {
			return fmt.Errorf("open entry %s: %w", f.Name, err)
		}
		err = writeFileAtomic(target, rc, info.Mode())
		rc.Close()
		if err != nil {
			return fmt.Errorf("write entry %s: %w", f.Name, err)
		}
		count++
		if onProgress != nil {
			onProgress(count, total)
		}
	}
	l.log("extract: zip -> %d files", count)
	if count == 0 {
		return fmt.Errorf("zip archive is empty")
	}
	return nil
}

func extractTarGz(l *logger, assetPath, destDir string, onProgress progressFunc) error {
	f, err := os.Open(assetPath)
	if err != nil {
		return fmt.Errorf("open tarball: %w", err)
	}
	defer f.Close()
	gz, err := gzip.NewReader(f)
	if err != nil {
		return fmt.Errorf("gzip reader: %w", err)
	}
	defer gz.Close()
	tr := tar.NewReader(gz)
	if onProgress != nil {
		onProgress(0, 0) // indeterminate for streaming gzip
	}
	count := 0
	for {
		hdr, err := tr.Next()
		if err == io.EOF {
			break
		}
		if err != nil {
			return fmt.Errorf("read tar: %w", err)
		}
		target, err := safeJoin(destDir, hdr.Name)
		if err != nil {
			return err
		}
		switch hdr.Typeflag {
		case tar.TypeDir:
			if err := os.MkdirAll(target, 0o755); err != nil {
				return fmt.Errorf("mkdir %s: %w", target, err)
			}
		case tar.TypeReg:
			if err := os.MkdirAll(filepath.Dir(target), 0o755); err != nil {
				return fmt.Errorf("mkdir parent of %s: %w", target, err)
			}
			if err := writeFileAtomic(target, tr, os.FileMode(hdr.Mode)); err != nil {
				return fmt.Errorf("write entry %s: %w", hdr.Name, err)
			}
			count++
			if onProgress != nil {
				onProgress(count, 0)
			}
		case tar.TypeSymlink, tar.TypeLink:
			// Links are refused outright: a link inside the payload could
			// redirect writes outside the install tree at apply time.
			return fmt.Errorf("archive contains a link entry (%s), refusing", hdr.Name)
		default:
			// Fifos/devices/sockets: not valid payload content, skip loudly.
			l.log("extract: skipping unusual entry type %d: %s", hdr.Typeflag, hdr.Name)
		}
	}
	l.log("extract: tar.gz -> %d files", count)
	if count == 0 {
		return fmt.Errorf("tarball contains no files")
	}
	return nil
}
