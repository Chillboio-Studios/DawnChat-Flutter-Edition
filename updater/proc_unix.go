//go:build !windows

package main

import (
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"syscall"
)

func processAlive(pid int) bool {
	proc, err := os.FindProcess(pid)
	if err != nil {
		return false
	}
	err = proc.Signal(syscall.Signal(0))
	return err == nil
}

// relaunch starts the updated app detached from our process group.
func relaunch(l *logger, exe string) {
	if runtime.GOOS == "darwin" {
		if bundle := macAppBundle(exe); bundle != "" {
			cmd := exec.Command("open", "-a", bundle)
			if err := cmd.Start(); err == nil {
				l.log("relaunched bundle %q via open", bundle)
				if cmd.Process != nil {
					cmd.Process.Release()
				}
				return
			}
		}
	}
	cmd := exec.Command(exe)
	cmd.Dir = filepath.Dir(exe)
	cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true}
	cmd.Stdout = nil
	cmd.Stderr = nil
	if err := cmd.Start(); err != nil {
		l.log("WARNING: relaunch failed: %v", err)
		return
	}
	l.log("relaunched %q", exe)
	if cmd.Process != nil {
		cmd.Process.Release()
	}
}
