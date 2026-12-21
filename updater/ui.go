package main

// progressUI is the minimal interface for showing update progress and fatal
// errors to the user without pulling in CGO or external GUI toolkits.
// Every platform implementation degrades silently to a no-op when headless.
type progressUI interface {
	SetStatus(text string)
	SetProgress(current, total int)
	ShowError(title, message string)
	Close()
}

type noopUI struct{}

func (noopUI) SetStatus(string)         {}
func (noopUI) SetProgress(int, int)     {}
func (noopUI) ShowError(string, string) {}
func (noopUI) Close()                   {}
