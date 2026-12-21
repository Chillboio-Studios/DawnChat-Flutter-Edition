//go:build darwin

package main

import (
	"os/exec"
)

type darwinUI struct{}

func newProgressUI() progressUI {
	return darwinUI{}
}

func (darwinUI) SetStatus(string)     {}
func (darwinUI) SetProgress(int, int) {}
func (darwinUI) Close()               {}

func (darwinUI) ShowError(title, message string) {
	// Pass title and message via argv — never string-interpolate into AppleScript.
	const script = `on run argv
display alert (item 1 of argv) message (item 2 of argv) as critical
end run`
	_ = exec.Command("osascript", "-e", script, title, message).Run()
}
