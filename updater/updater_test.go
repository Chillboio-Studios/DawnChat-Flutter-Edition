package main

import (
	"archive/tar"
	"archive/zip"
	"compress/gzip"
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

// fixture builds a fake install tree plus a staging dir containing a real
// zip asset — the shape the shipping flow actually produces.
func fixture(t *testing.T) (*Job, string) {
	t.Helper()
	base := t.TempDir()

	install := filepath.Join(base, "apps", "DawnChat")
	if err := os.MkdirAll(filepath.Join(install, "data"), 0755); err != nil {
		t.Fatal(err)
	}
	os.WriteFile(filepath.Join(install, "DawnChat.exe"), []byte("old exe"), 0755)
	os.WriteFile(filepath.Join(install, "extra_old.dll"), []byte("old"), 0644)
	os.WriteFile(filepath.Join(install, "data", "old.dat"), []byte("old"), 0644)

	// Staging must be inside OS temp with the prefix for validation to pass.
	staging, err := os.MkdirTemp("", "dawnchat-update-test")
	if err != nil {
		t.Fatal(err)
	}
	asset := filepath.Join(staging, "dawnchat-windows.zip")
	writeTestZip(t, asset, map[string]string{
		"DawnChat.exe":  "new exe",
		"data/app.so":   "new",
		"flutter.dll":   "new flutter",
	})

	job := &Job{
		PID:        1, // pid 1 is never us; wait loop handles it via timeout in real runs
		StagingDir: staging,
		AssetPath:  asset,
		ExePath:    filepath.Join(install, "DawnChat.exe"),
	}
	return job, base
}

func writeTestZip(t *testing.T, path string, files map[string]string) {
	t.Helper()
	f, err := os.Create(path)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	zw := zip.NewWriter(f)
	for name, body := range files {
		w, err := zw.Create(name)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := w.Write([]byte(body)); err != nil {
			t.Fatal(err)
		}
	}
	if err := zw.Close(); err != nil {
		t.Fatal(err)
	}
}

// extractFixture validates, extracts, and payload-validates — the full
// pre-apply pipeline — returning the job ready for apply.
func extractFixture(t *testing.T, job *Job) {
	t.Helper()
	if err := validateJob(job); err != nil {
		t.Fatalf("validateJob: %v", err)
	}
	extracted := filepath.Join(job.StagingDir, "extracted")
	if err := os.MkdirAll(extracted, 0755); err != nil {
		t.Fatal(err)
	}
	l := &logger{}
	if err := extractAsset(l, job.AssetPath, extracted, nil); err != nil {
		t.Fatalf("extractAsset: %v", err)
	}
	job.PayloadDir = extracted
	if err := validatePayload(job); err != nil {
		t.Fatalf("validatePayload: %v", err)
	}
}

func TestValidateAcceptsFixture(t *testing.T) {
	job, _ := fixture(t)
	if err := validateJob(job); err != nil {
		t.Fatalf("fixture should validate: %v", err)
	}
	// Install dir must have been derived from the exe path.
	want := filepath.Dir(job.ExePath)
	if job.InstallDir != want {
		t.Fatalf("install dir derivation wrong: got %q want %q", job.InstallDir, want)
	}
}

func TestValidateRefusesShallowInstall(t *testing.T) {
	job, _ := fixture(t)
	// One level below root, e.g. C:\DawnChat\DawnChat.exe
	root := filepath.VolumeName(job.ExePath) + string(filepath.Separator)
	job.ExePath = filepath.Join(root, "DawnChat", "DawnChat.exe")
	if err := validateJob(job); err == nil {
		t.Fatal("must refuse one-level-deep install dir")
	}
}

func TestValidateRefusesHomeInstall(t *testing.T) {
	job, _ := fixture(t)
	home, err := os.UserHomeDir()
	if err != nil {
		t.Skip("no home")
	}
	job.ExePath = filepath.Join(home, "DawnChat.exe")
	if err := validateJob(job); err == nil {
		t.Fatal("must refuse home directory as install dir")
	}
}

func TestValidateRefusesDesktopInstall(t *testing.T) {
	job, _ := fixture(t)
	home, err := os.UserHomeDir()
	if err != nil {
		t.Skip("no home")
	}
	job.ExePath = filepath.Join(home, "Desktop", "DawnChat.exe")
	if err := validateJob(job); err == nil {
		t.Fatal("must refuse Desktop as install dir")
	}
}

func TestValidateAcceptsAppImageInDownloads(t *testing.T) {
	home, err := os.UserHomeDir()
	if err != nil {
		t.Skip("no home")
	}
	downloads := filepath.Join(home, "Downloads")
	if err := os.MkdirAll(downloads, 0o755); err != nil {
		t.Skipf("cannot create Downloads: %v", err)
	}
	appImg := filepath.Join(downloads, "DawnChat-test-updater.AppImage")
	if err := os.WriteFile(appImg, []byte("old appimage"), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.Remove(appImg) })

	staging, err := os.MkdirTemp("", "dawnchat-update-test")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(staging) })
	asset := filepath.Join(staging, "DawnChat-x86_64.AppImage")
	if err := os.WriteFile(asset, []byte("new appimage"), 0o755); err != nil {
		t.Fatal(err)
	}

	job := &Job{
		PID:          1,
		StagingDir:   staging,
		AssetPath:    asset,
		ExePath:      appImg,
		AppImagePath: appImg,
	}
	if err := validateJob(job); err != nil {
		t.Fatalf("AppImage in Downloads should validate: %v", err)
	}
}

func TestValidateRefusesMissingExe(t *testing.T) {
	job, _ := fixture(t)
	os.Remove(job.ExePath)
	if err := validateJob(job); err == nil {
		t.Fatal("must refuse when exe missing — install dir unproven")
	}
}

func TestValidateRefusesAssetOutsideStaging(t *testing.T) {
	job, base := fixture(t)
	outside := filepath.Join(base, "elsewhere.zip")
	writeTestZip(t, outside, map[string]string{"x": "x"})
	job.AssetPath = outside
	if err := validateJob(job); err == nil {
		t.Fatal("must refuse asset outside staging")
	}
}

func TestValidateRefusesMissingAsset(t *testing.T) {
	job, _ := fixture(t)
	os.Remove(job.AssetPath)
	if err := validateJob(job); err == nil {
		t.Fatal("must refuse missing asset")
	}
}

func TestValidateRefusesStagingOutsideTemp(t *testing.T) {
	job, _ := fixture(t)
	// A volume-root path is certainly outside the OS temp. The staging gates
	// run before asset existence checks, so the temp-containment refusal is
	// what fires here.
	root := filepath.VolumeName(os.TempDir()) + string(filepath.Separator)
	job.StagingDir = filepath.Join(root, "dawnchat-update-outside")
	if err := validateJob(job); err == nil {
		t.Fatal("must refuse staging outside OS temp")
	}
}

func TestValidateRefusesStagingWithoutPrefix(t *testing.T) {
	job, _ := fixture(t)
	noprefix, err := os.MkdirTemp("", "other-prefix")
	if err != nil {
		t.Fatal(err)
	}
	moved := filepath.Join(noprefix, "asset.zip")
	os.Rename(job.AssetPath, moved)
	job.StagingDir = noprefix
	job.AssetPath = moved
	if err := validateJob(job); err == nil {
		t.Fatal("must refuse staging without the expected prefix")
	}
}

func TestValidateRefusesEmptyPaths(t *testing.T) {
	job, _ := fixture(t)
	job.ExePath = ""
	if err := validateJob(job); err == nil {
		t.Fatal("must refuse empty exe path")
	}
}

func TestPayloadRefusesOverlap(t *testing.T) {
	job, _ := fixture(t)
	if err := validateJob(job); err != nil {
		t.Fatal(err)
	}
	// Point payload at a tree containing the install dir.
	job.PayloadDir = filepath.Dir(filepath.Dir(job.InstallDir))
	if err := validatePayload(job); err == nil {
		t.Fatal("must refuse overlapping install/payload")
	}
}

func TestPayloadRefusesOutsideStaging(t *testing.T) {
	job, base := fixture(t)
	if err := validateJob(job); err != nil {
		t.Fatal(err)
	}
	job.PayloadDir = filepath.Join(base, "elsewhere")
	os.MkdirAll(job.PayloadDir, 0755)
	if err := validatePayload(job); err == nil {
		t.Fatal("must refuse payload outside staging")
	}
}

func TestExtractZipPopulatesTree(t *testing.T) {
	job, _ := fixture(t)
	extractFixture(t, job)
	for _, rel := range []string{"DawnChat.exe", "data/app.so", "flutter.dll"} {
		if _, err := os.Stat(filepath.Join(job.PayloadDir, filepath.FromSlash(rel))); err != nil {
			t.Fatalf("extracted file missing: %s", rel)
		}
	}
	data, _ := os.ReadFile(filepath.Join(job.PayloadDir, "DawnChat.exe"))
	if string(data) != "new exe" {
		t.Fatalf("extracted content wrong: %q", data)
	}
}

func TestExtractZipSlipRefused(t *testing.T) {
	staging, err := os.MkdirTemp("", "dawnchat-update-test")
	if err != nil {
		t.Fatal(err)
	}
	// Hand-craft a zip with an escaping entry.
	asset := filepath.Join(staging, "evil.zip")
	f, err := os.Create(asset)
	if err != nil {
		t.Fatal(err)
	}
	zw := zip.NewWriter(f)
	w, err := zw.Create("../../evil.txt")
	if err != nil {
		t.Fatal(err)
	}
	w.Write([]byte("evil"))
	zw.Close()
	f.Close()

	dest := filepath.Join(staging, "extracted")
	os.MkdirAll(dest, 0755)
	l := &logger{}
	if err := extractAsset(l, asset, dest, nil); err == nil {
		t.Fatal("must refuse zip-slip entries")
	}
}

func TestExtractZipEscapingSymlinkRefused(t *testing.T) {
	staging, err := os.MkdirTemp("", "dawnchat-update-test")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(staging) })

	for _, linkTarget := range []string{"/etc/passwd", "../../outside.txt"} {
		asset := filepath.Join(staging, "evil-sym.zip")
		f, err := os.Create(asset)
		if err != nil {
			t.Fatal(err)
		}
		zw := zip.NewWriter(f)
		hdr := &zip.FileHeader{Name: "badlink"}
		hdr.SetMode(os.ModeSymlink | 0o777)
		w, err := zw.CreateHeader(hdr)
		if err != nil {
			t.Fatal(err)
		}
		w.Write([]byte(linkTarget))
		zw.Close()
		f.Close()

		dest := filepath.Join(staging, "extracted")
		os.RemoveAll(dest)
		os.MkdirAll(dest, 0o755)
		l := &logger{}
		if err := extractAsset(l, asset, dest, nil); err == nil {
			t.Fatalf("must refuse escaping zip symlink -> %q", linkTarget)
		}
	}
}

func TestExtractZipValidRelativeSymlink(t *testing.T) {
	staging, err := os.MkdirTemp("", "dawnchat-update-test")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(staging) })

	asset := filepath.Join(staging, "bundle.zip")
	f, err := os.Create(asset)
	if err != nil {
		t.Fatal(err)
	}
	zw := zip.NewWriter(f)
	w, err := zw.Create("Versions/A/lib.dylib")
	if err != nil {
		t.Fatal(err)
	}
	w.Write([]byte("dylib"))
	hdr := &zip.FileHeader{Name: "Versions/Current"}
	hdr.SetMode(os.ModeSymlink | 0o777)
	sw, err := zw.CreateHeader(hdr)
	if err != nil {
		t.Fatal(err)
	}
	sw.Write([]byte("A"))
	zw.Close()
	f.Close()

	dest := filepath.Join(staging, "extracted")
	os.MkdirAll(dest, 0o755)
	l := &logger{}
	if err := extractAsset(l, asset, dest, nil); err != nil {
		t.Fatalf("valid relative symlink should extract: %v", err)
	}
	got, err := os.Readlink(filepath.Join(dest, "Versions", "Current"))
	if err != nil || got != "A" {
		t.Fatalf("expected symlink -> A, got %q (err=%v)", got, err)
	}
}

func TestSafeJoinRefusesNullByte(t *testing.T) {
	if _, err := safeJoin(t.TempDir(), "foo\x00bar"); err == nil {
		t.Fatal("must refuse null byte in archive entry")
	}
}

func TestExtractTarGz(t *testing.T) {
	staging, err := os.MkdirTemp("", "dawnchat-update-test")
	if err != nil {
		t.Fatal(err)
	}
	asset := filepath.Join(staging, "dawnchat-linux.tar.gz")
	f, err := os.Create(asset)
	if err != nil {
		t.Fatal(err)
	}
	gz := gzip.NewWriter(f)
	tw := tar.NewWriter(gz)
	body := []byte("binary")
	tw.WriteHeader(&tar.Header{Name: "dawnchat", Mode: 0755, Size: int64(len(body)), Typeflag: tar.TypeReg})
	tw.Write(body)
	body2 := []byte("lib")
	tw.WriteHeader(&tar.Header{Name: "lib/libflutter.so", Mode: 0644, Size: int64(len(body2)), Typeflag: tar.TypeReg})
	tw.Write(body2)
	tw.Close()
	gz.Close()
	f.Close()

	dest := filepath.Join(staging, "extracted")
	os.MkdirAll(dest, 0755)
	l := &logger{}
	if err := extractAsset(l, asset, dest, nil); err != nil {
		t.Fatalf("tar.gz extraction failed: %v", err)
	}
	if _, err := os.Stat(filepath.Join(dest, "dawnchat")); err != nil {
		t.Fatal("tar entry missing")
	}
	if _, err := os.Stat(filepath.Join(dest, "lib", "libflutter.so")); err != nil {
		t.Fatal("nested tar entry missing")
	}
}

func TestExtractTarLinkRefused(t *testing.T) {
	staging, err := os.MkdirTemp("", "dawnchat-update-test")
	if err != nil {
		t.Fatal(err)
	}
	asset := filepath.Join(staging, "evil.tar.gz")
	f, err := os.Create(asset)
	if err != nil {
		t.Fatal(err)
	}
	gz := gzip.NewWriter(f)
	tw := tar.NewWriter(gz)
	tw.WriteHeader(&tar.Header{Name: "link", Typeflag: tar.TypeSymlink, Linkname: "/etc/passwd"})
	tw.Close()
	gz.Close()
	f.Close()

	dest := filepath.Join(staging, "extracted")
	os.MkdirAll(dest, 0755)
	l := &logger{}
	if err := extractAsset(l, asset, dest, nil); err == nil {
		t.Fatal("must refuse link entries in tarballs")
	}
}

func TestExtractUnknownFormatRefused(t *testing.T) {
	staging, err := os.MkdirTemp("", "dawnchat-update-test")
	if err != nil {
		t.Fatal(err)
	}
	asset := filepath.Join(staging, "mystery.bin")
	os.WriteFile(asset, []byte("?"), 0644)
	dest := filepath.Join(staging, "extracted")
	os.MkdirAll(dest, 0755)
	l := &logger{}
	if err := extractAsset(l, asset, dest, nil); err == nil {
		t.Fatal("must refuse unknown asset formats")
	}
}

func TestApplyTreeOverlaysAndPreservesExtras(t *testing.T) {
	job, _ := fixture(t)
	extractFixture(t, job)
	l := &logger{}
	var lastCur, lastTotal int
	if err := applyTree(l, job, func(cur, total int) {
		lastCur = cur
		lastTotal = total
	}); err != nil {
		t.Fatalf("apply failed: %v", err)
	}
	if lastTotal != 3 || lastCur != 3 {
		t.Fatalf("progress callback wrong: got %d/%d want 3/3", lastCur, lastTotal)
	}
	// new exe copied
	data, _ := os.ReadFile(filepath.Join(job.InstallDir, "DawnChat.exe"))
	if string(data) != "new exe" {
		t.Fatalf("exe not updated: %q", data)
	}
	// payload-only file copied
	if _, err := os.Stat(filepath.Join(job.InstallDir, "data", "app.so")); err != nil {
		t.Fatal("payload file missing")
	}
	// pre-existing extra file PRESERVED
	if _, err := os.Stat(filepath.Join(job.InstallDir, "extra_old.dll")); err != nil {
		t.Fatal("pre-existing install file was deleted — copy-only invariant violated")
	}
	// old data file preserved
	if _, err := os.Stat(filepath.Join(job.InstallDir, "data", "old.dat")); err != nil {
		t.Fatal("pre-existing data file was deleted")
	}
}

func TestCleanupStagingRefusesNonTemp(t *testing.T) {
	l := &logger{}
	base := t.TempDir()
	evil := filepath.Join(base, "important")
	os.MkdirAll(evil, 0755)
	os.WriteFile(filepath.Join(evil, "keep.txt"), []byte("keep"), 0644)
	if err := cleanupStaging(l, evil); err == nil {
		t.Fatal("must refuse to delete non-temp dir")
	}
	if _, err := os.Stat(filepath.Join(evil, "keep.txt")); err != nil {
		t.Fatal("file was deleted despite refusal")
	}
}

func TestCleanupStagingDeletesValid(t *testing.T) {
	l := &logger{}
	staging, err := os.MkdirTemp("", "dawnchat-update-test")
	if err != nil {
		t.Fatal(err)
	}
	os.WriteFile(filepath.Join(staging, "x"), []byte("x"), 0644)
	if err := cleanupStaging(l, staging); err != nil {
		t.Fatalf("valid staging cleanup failed: %v", err)
	}
	if _, err := os.Stat(staging); !os.IsNotExist(err) {
		t.Fatal("staging not deleted")
	}
}

func TestCleanupStagingRefusesTempRootItself(t *testing.T) {
	l := &logger{}
	if err := cleanupStaging(l, os.TempDir()); err == nil {
		t.Fatal("must refuse to delete the temp root")
	}
	if _, err := os.Stat(os.TempDir()); err != nil {
		t.Fatal("temp root was deleted!")
	}
}

func TestJobParsing(t *testing.T) {
	job, _ := fixture(t)
	raw, err := json.Marshal(job)
	if err != nil {
		t.Fatal(err)
	}
	var back Job
	if err := json.Unmarshal(raw, &back); err != nil {
		t.Fatal(err)
	}
	if back.ExePath != job.ExePath || back.AssetPath != job.AssetPath || back.StagingDir != job.StagingDir {
		t.Fatal("roundtrip mismatch")
	}
	// PayloadDir must NOT roundtrip — it is derived, never caller-supplied.
	if back.PayloadDir != "" {
		t.Fatal("payload_dir must never deserialize from the job file")
	}
}

func TestMacBundleDetection(t *testing.T) {
	got := macAppBundle("/Applications/DawnChat.app/Contents/MacOS/DawnChat")
	if filepath.ToSlash(got) != "/Applications/DawnChat.app" {
		t.Fatalf("mac bundle detection wrong: %q", got)
	}
	if macAppBundle("/opt/dawnchat/DawnChat") != "" {
		t.Fatal("non-bundle path must not detect as bundle")
	}
	if macAppBundle(`C:\apps\DawnChat\DawnChat.exe`) != "" {
		t.Fatal("windows path must not detect as bundle")
	}
}
