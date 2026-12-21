package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

// fixture builds a fake install + staging + payload tree in a temp dir.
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
	payload := filepath.Join(staging, "extracted")
	os.MkdirAll(filepath.Join(payload, "data"), 0755)
	os.WriteFile(filepath.Join(payload, "DawnChat.exe"), []byte("new exe"), 0755)
	os.WriteFile(filepath.Join(payload, "data", "app.so"), []byte("new"), 0644)

	job := &Job{
		PID:        1, // pid 1 is never us; wait loop handles it via timeout in real runs
		InstallDir: install,
		PayloadDir: payload,
		StagingDir: staging,
		ExePath:    filepath.Join(install, "DawnChat.exe"),
	}
	return job, base
}

func TestValidateAcceptsFixture(t *testing.T) {
	job, _ := fixture(t)
	if err := validateJob(job); err != nil {
		t.Fatalf("fixture should validate: %v", err)
	}
}

func TestValidateRefusesRootInstall(t *testing.T) {
	job, _ := fixture(t)
	job.InstallDir = filepath.VolumeName(job.InstallDir) + string(filepath.Separator)
	if err := validateJob(job); err == nil {
		t.Fatal("must refuse filesystem root install dir")
	}
}

func TestValidateRefusesShallowInstall(t *testing.T) {
	job, _ := fixture(t)
	// One level below root, e.g. C:\DawnChat
	root := filepath.VolumeName(job.InstallDir) + string(filepath.Separator)
	job.InstallDir = filepath.Join(root, "DawnChat")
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
	job.InstallDir = home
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
	job.InstallDir = filepath.Join(home, "Desktop")
	if err := validateJob(job); err == nil {
		t.Fatal("must refuse Desktop as install dir")
	}
}

func TestValidateRefusesMissingInstall(t *testing.T) {
	job, _ := fixture(t)
	job.InstallDir = job.InstallDir + "-nonexistent"
	if err := validateJob(job); err == nil {
		t.Fatal("must refuse missing install dir")
	}
}

func TestValidateRefusesPayloadOutsideStaging(t *testing.T) {
	job, _ := fixture(t)
	outside := filepath.Join(filepath.Dir(job.StagingDir), "elsewhere")
	job.PayloadDir = outside
	if err := validateJob(job); err == nil {
		t.Fatal("must refuse payload outside staging")
	}
}

func TestValidateRefusesStagingOutsideTemp(t *testing.T) {
	job, base := fixture(t)
	evil := filepath.Join(base, "not-temp-staging")
	os.MkdirAll(evil, 0755)
	// move payload under it so payload-inside-staging stays consistent
	job.StagingDir = evil
	job.PayloadDir = filepath.Join(evil, "extracted")
	if err := validateJob(job); err == nil {
		t.Fatal("must refuse staging outside OS temp")
	}
}

func TestValidateRefusesOverlap(t *testing.T) {
	job, _ := fixture(t)
	// install inside payload
	job.InstallDir = filepath.Join(job.PayloadDir, "sub")
	os.MkdirAll(job.InstallDir, 0755)
	job.ExePath = filepath.Join(job.InstallDir, "DawnChat.exe")
	os.WriteFile(job.ExePath, []byte("x"), 0755)
	if err := validateJob(job); err == nil {
		t.Fatal("must refuse overlapping install/payload")
	}
}

func TestValidateRefusesMissingExe(t *testing.T) {
	job, _ := fixture(t)
	os.Remove(job.ExePath)
	if err := validateJob(job); err == nil {
		t.Fatal("must refuse when exe missing — install dir unproven")
	}
}

func TestValidateRefusesEmptyPaths(t *testing.T) {
	job, _ := fixture(t)
	job.InstallDir = ""
	if err := validateJob(job); err == nil {
		t.Fatal("must refuse empty install dir")
	}
}

func TestApplyTreeOverlaysAndPreservesExtras(t *testing.T) {
	job, _ := fixture(t)
	if err := validateJob(job); err != nil {
		t.Fatal(err)
	}
	l := &logger{}
	if err := applyTree(l, job); err != nil {
		t.Fatalf("apply failed: %v", err)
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
	if back.InstallDir != job.InstallDir {
		t.Fatal("roundtrip mismatch")
	}
}
