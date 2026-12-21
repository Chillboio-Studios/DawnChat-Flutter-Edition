package main

import (
	"time"
)

// waitForProcessExit polls until the launching process is gone. If it is
// still alive after the timeout we proceed anyway with a loud warning — the
// per-file copy retries absorb small overlaps, and the worst case is a failed
// update, never damaged user data.
func waitForProcessExit(l *logger, pid int, timeout time.Duration) {
	deadline := time.Now().Add(timeout)
	for time.Now().Before(deadline) {
		if !processAlive(pid) {
			l.log("process %d exited", pid)
			// Give the OS a beat to release file handles.
			time.Sleep(500 * time.Millisecond)
			return
		}
		time.Sleep(300 * time.Millisecond)
	}
	l.log("WARNING: process %d still alive after %s; proceeding anyway", pid, timeout)
}
