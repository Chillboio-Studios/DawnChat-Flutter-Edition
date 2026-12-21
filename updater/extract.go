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

// extractAsset materializes the update payload into destDir and returns nil.
// The asset format is detected by extension, matching what CI publishes.
func extractAsset(l *logger, assetPath, destDir string) error {
	lower := strings.ToLower(assetPath)
	switch {
	case strings.HasSuffix(lower, ".appimage"):
		// No archive: the AppImage file is the payload. The apply step treats
		// it as a single-file replacement.
		target := filepath.Join(destDir, "DawnChat.AppImage")
		l.log("extract: appimage passthrough -> %s", target)
		return copyFile(assetPath, target, 0o755)
	case strings.HasSuffix(lower, ".zip"):
		return extractZip(l, assetPath, destDir)
	case strings.HasSuffix(lower, ".tar.gz"), strings.HasSuffix(lower, ".tgz"):
		return extractTarGz(l, assetPath, destDir)
	default:
		return fmt.Errorf("unsupported asset format: %s", filepath.Base(assetPath))
	}
}

// safeJoin rejects archive entries that escape destDir (zip-slip). Returns
// the cleaned absolute target path or an error.
func safeJoin(destDir, entryName string) (string, error) {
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

func extractZip(l *logger, assetPath, destDir string) error {
	r, err := zip.OpenReader(assetPath)
	if err != nil {
		return fmt.Errorf("open zip: %w", err)
	}
	defer r.Close()
	count := 0
	for _, f := range r.File {
		target, err := safeJoin(destDir, f.Name)
		if err != nil {
			return err
		}
		if f.FileInfo().IsDir() {
			if err := os.MkdirAll(target, 0o755); err != nil {
				return fmt.Errorf("mkdir %s: %w", target, err)
			}
			continue
		}
		if err := os.MkdirAll(filepath.Dir(target), 0o755); err != nil {
			return fmt.Errorf("mkdir parent of %s: %w", target, err)
		}
		rc, err := f.Open()
		if err != nil {
			return fmt.Errorf("open entry %s: %w", f.Name, err)
		}
		err = writeFileAtomic(target, rc, f.FileInfo().Mode())
		rc.Close()
		if err != nil {
			return fmt.Errorf("write entry %s: %w", f.Name, err)
		}
		count++
	}
	l.log("extract: zip -> %d files", count)
	if count == 0 {
		return fmt.Errorf("zip archive is empty")
	}
	return nil
}

func extractTarGz(l *logger, assetPath, destDir string) error {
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
