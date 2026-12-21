//go:build linux

package main

import (
	"fmt"
	"io"
	"os"
	"os/exec"
	"strings"
	"sync"
)

type linuxUI struct {
	mu     sync.Mutex
	cmd    *exec.Cmd
	stdin  io.WriteCloser
	zenity string
	closed bool
}

func newProgressUI() progressUI {
	if os.Getenv("DISPLAY") == "" && os.Getenv("WAYLAND_DISPLAY") == "" {
		return noopUI{}
	}
	zenity, err := exec.LookPath("zenity")
	if err != nil {
		return noopUI{}
	}
	cmd := exec.Command(
		zenity,
		"--progress",
		"--title=DawnChat Updater",
		"--text=Preparing update...",
		"--percentage=0",
		"--auto-close",
		"--no-cancel",
		"--width=380",
	)
	stdin, err := cmd.StdinPipe()
	if err != nil {
		return noopUI{}
	}
	if err := cmd.Start(); err != nil {
		stdin.Close()
		return noopUI{}
	}
	return &linuxUI{cmd: cmd, stdin: stdin, zenity: zenity}
}

func (u *linuxUI) SetStatus(text string) {
	u.mu.Lock()
	defer u.mu.Unlock()
	if u.closed || u.stdin == nil {
		return
	}
	clean := strings.ReplaceAll(text, "\n", " ")
	fmt.Fprintf(u.stdin, "# %s\n", clean)
}

func (u *linuxUI) SetProgress(current, total int) {
	u.mu.Lock()
	defer u.mu.Unlock()
	if u.closed || u.stdin == nil || total <= 0 {
		return
	}
	pct := (current * 100) / total
	if pct < 0 {
		pct = 0
	}
	// Cap at 99 until Close() so --auto-close does not dismiss early.
	if pct > 99 {
		pct = 99
	}
	fmt.Fprintf(u.stdin, "%d\n", pct)
}

func (u *linuxUI) ShowError(title, message string) {
	u.Close()
	if u.zenity == "" {
		return
	}
	_ = exec.Command(
		u.zenity,
		"--error",
		"--title="+title,
		"--text="+message,
		"--width=420",
	).Run()
}

func (u *linuxUI) Close() {
	u.mu.Lock()
	if u.closed {
		u.mu.Unlock()
		return
	}
	u.closed = true
	stdin := u.stdin
	cmd := u.cmd
	u.stdin = nil
	u.cmd = nil
	u.mu.Unlock()

	if stdin != nil {
		fmt.Fprintln(stdin, "100")
		stdin.Close()
	}
	if cmd != nil {
		_ = cmd.Wait()
	}
}
