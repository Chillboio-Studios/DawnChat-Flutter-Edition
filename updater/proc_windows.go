//go:build windows

package main

import (
	"os/exec"
	"path/filepath"
	"syscall"
)

func processAlive(pid int) bool {
	const processQueryLimitedInformation = 0x1000
	h, err := syscall.OpenProcess(processQueryLimitedInformation, false, uint32(pid))
	if err != nil {
		return false
	}
	defer syscall.CloseHandle(h)
	var code uint32
	if err := syscall.GetExitCodeProcess(h, &code); err != nil {
		return false
	}
	const stillActive = 259
	return code == stillActive
}

// relaunch starts the updated app detached. The updater binary is compiled
// with -H windowsgui, so neither it nor the child ever shows a console window.
func relaunch(l *logger, exe string) {
	cmd := exec.Command(exe)
	cmd.Dir = filepath.Dir(exe)
	cmd.SysProcAttr = &syscall.SysProcAttr{
		CreationFlags: 0x00000008 | 0x00000200, // DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP
	}
	if err := cmd.Start(); err != nil {
		l.log("WARNING: relaunch failed: %v", err)
		return
	}
	l.log("relaunched %q", exe)
	// Do not wait — the child outlives us.
	if cmd.Process != nil {
		cmd.Process.Release()
	}
}

