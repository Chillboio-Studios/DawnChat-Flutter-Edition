//go:build windows

package main

import (
	"runtime"
	"sync"
	"syscall"
	"unsafe"
)

var (
	user32   = syscall.NewLazyDLL("user32.dll")
	gdi32    = syscall.NewLazyDLL("gdi32.dll")
	comctl32 = syscall.NewLazyDLL("comctl32.dll")
	kernel32 = syscall.NewLazyDLL("kernel32.dll")

	procInitCommonControlsEx = comctl32.NewProc("InitCommonControlsEx")
	procGetModuleHandleW     = kernel32.NewProc("GetModuleHandleW")
	procRegisterClassExW     = user32.NewProc("RegisterClassExW")
	procCreateWindowExW      = user32.NewProc("CreateWindowExW")
	procDefWindowProcW       = user32.NewProc("DefWindowProcW")
	procGetMessageW          = user32.NewProc("GetMessageW")
	procTranslateMessage     = user32.NewProc("TranslateMessage")
	procDispatchMessageW     = user32.NewProc("DispatchMessageW")
	procPostQuitMessage      = user32.NewProc("PostQuitMessage")
	procPostMessageW         = user32.NewProc("PostMessageW")
	procSendMessageW         = user32.NewProc("SendMessageW")
	procSetWindowTextW       = user32.NewProc("SetWindowTextW")
	procDestroyWindow        = user32.NewProc("DestroyWindow")
	procShowWindow           = user32.NewProc("ShowWindow")
	procUpdateWindow         = user32.NewProc("UpdateWindow")
	procGetSystemMetrics     = user32.NewProc("GetSystemMetrics")
	procLoadCursorW          = user32.NewProc("LoadCursorW")
	procMessageBoxW          = user32.NewProc("MessageBoxW")
	procGetWindowLongPtrW    = user32.NewProc("GetWindowLongPtrW")
	procSetWindowLongPtrW    = user32.NewProc("SetWindowLongPtrW")
	procCreateFontW          = gdi32.NewProc("CreateFontW")
	procDeleteObject         = gdi32.NewProc("DeleteObject")
)

const (
	wsOverlapped = 0x00000000
	wsCaption    = 0x00C00000
	wsVisible    = 0x10000000
	wsChild      = 0x40000000

	wsExTopmost = 0x00000008

	ssLeft         = 0x00000000
	ssEndEllipsis  = 0x00008000
	pbsSmooth      = 0x01
	pbsMarquee     = 0x08
	pbmSetRange32  = 0x0406
	pbmSetPos      = 0x0402
	pbmSetMarquee  = 0x040A
	wmDestroy      = 0x0002
	wmClose        = 0x0010
	wmSetFont      = 0x0030
	swShow         = 5
	smCxScreen     = 0
	smCyScreen     = 1
	idcArrow       = 32512
	colorBtnFace   = 15
	gwlStyle       = ^uintptr(15) // -16
	iccProgress    = 0x00000020
	fwNormal       = 400
	fwSemiBold     = 600
	defaultCharset = 1
	mbOK           = 0x00000000
	mbIconError    = 0x00000010
	mbTopmost      = 0x00040000
)

type initCommonControlsEx struct {
	dwSize uint32
	dwICC  uint32
}

type wndClassExW struct {
	cbSize        uint32
	style         uint32
	lpfnWndProc   uintptr
	cbClsExtra    int32
	cbWndExtra    int32
	hInstance     uintptr
	hIcon         uintptr
	hCursor       uintptr
	hbrBackground uintptr
	lpszMenuName  *uint16
	lpszClassName *uint16
	hIconSm       uintptr
}

type point struct {
	x, y int32
}

type msg struct {
	hwnd    uintptr
	message uint32
	wParam  uintptr
	lParam  uintptr
	time    uint32
	pt      point
}

type winUI struct {
	mu       sync.Mutex
	hwnd     uintptr
	status   uintptr
	progress uintptr
	marquee  bool
	closed   bool
	done     chan struct{}
}

func newProgressUI() progressUI {
	u := &winUI{done: make(chan struct{})}
	ready := make(chan bool, 1)
	go u.run(ready)
	if !<-ready {
		return noopUI{}
	}
	return u
}

func utf16Ptr(s string) *uint16 {
	p, _ := syscall.UTF16PtrFromString(s)
	return p
}

func (u *winUI) run(ready chan<- bool) {
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	defer close(u.done)

	icc := initCommonControlsEx{
		dwSize: uint32(unsafe.Sizeof(initCommonControlsEx{})),
		dwICC:  iccProgress,
	}
	procInitCommonControlsEx.Call(uintptr(unsafe.Pointer(&icc)))

	hInst, _, _ := procGetModuleHandleW.Call(0)
	cursor, _, _ := procLoadCursorW.Call(0, idcArrow)
	className := utf16Ptr("DawnChatUpdaterWnd")

	wndProc := syscall.NewCallback(func(hwnd uintptr, message uint32, wParam, lParam uintptr) uintptr {
		switch message {
		case wmClose:
			procDestroyWindow.Call(hwnd)
			return 0
		case wmDestroy:
			procPostQuitMessage.Call(0)
			return 0
		}
		ret, _, _ := procDefWindowProcW.Call(hwnd, uintptr(message), wParam, lParam)
		return ret
	})

	wc := wndClassExW{
		cbSize:        uint32(unsafe.Sizeof(wndClassExW{})),
		lpfnWndProc:   wndProc,
		hInstance:     hInst,
		hCursor:       cursor,
		hbrBackground: uintptr(colorBtnFace + 1),
		lpszClassName: className,
	}
	procRegisterClassExW.Call(uintptr(unsafe.Pointer(&wc)))

	const winW, winH = 420, 148
	screenW, _, _ := procGetSystemMetrics.Call(smCxScreen)
	screenH, _, _ := procGetSystemMetrics.Call(smCyScreen)
	x := (int(screenW) - winW) / 2
	y := (int(screenH) - winH) / 2
	if x < 0 {
		x = 0
	}
	if y < 0 {
		y = 0
	}

	hwnd, _, _ := procCreateWindowExW.Call(
		wsExTopmost,
		uintptr(unsafe.Pointer(className)),
		uintptr(unsafe.Pointer(utf16Ptr("DawnChat Updater"))),
		wsOverlapped|wsCaption|wsVisible,
		uintptr(x), uintptr(y), winW, winH,
		0, 0, hInst, 0,
	)
	if hwnd == 0 {
		ready <- false
		return
	}

	titleFont := createSegoeFont(19, fwSemiBold)
	bodyFont := createSegoeFont(15, fwNormal)
	defer func() {
		if titleFont != 0 {
			procDeleteObject.Call(titleFont)
		}
		if bodyFont != 0 {
			procDeleteObject.Call(bodyFont)
		}
	}()

	staticClass := utf16Ptr("STATIC")
	titleCtrl, _, _ := procCreateWindowExW.Call(
		0,
		uintptr(unsafe.Pointer(staticClass)),
		uintptr(unsafe.Pointer(utf16Ptr("Updating DawnChat..."))),
		wsChild|wsVisible|ssLeft,
		20, 16, 370, 24,
		hwnd, 0, hInst, 0,
	)
	if titleFont != 0 && titleCtrl != 0 {
		procSendMessageW.Call(titleCtrl, wmSetFont, titleFont, 1)
	}

	statusCtrl, _, _ := procCreateWindowExW.Call(
		0,
		uintptr(unsafe.Pointer(staticClass)),
		uintptr(unsafe.Pointer(utf16Ptr("Preparing update..."))),
		wsChild|wsVisible|ssLeft|ssEndEllipsis,
		20, 44, 370, 20,
		hwnd, 0, hInst, 0,
	)
	if bodyFont != 0 && statusCtrl != 0 {
		procSendMessageW.Call(statusCtrl, wmSetFont, bodyFont, 1)
	}

	progClass := utf16Ptr("msctls_progress32")
	progCtrl, _, _ := procCreateWindowExW.Call(
		0,
		uintptr(unsafe.Pointer(progClass)),
		0,
		wsChild|wsVisible|pbsSmooth|pbsMarquee,
		20, 76, 370, 20,
		hwnd, 0, hInst, 0,
	)
	if progCtrl != 0 {
		procSendMessageW.Call(progCtrl, pbmSetRange32, 0, 1000)
		procSendMessageW.Call(progCtrl, pbmSetMarquee, 1, 30)
	}

	u.mu.Lock()
	u.hwnd = hwnd
	u.status = statusCtrl
	u.progress = progCtrl
	u.marquee = true
	u.mu.Unlock()

	procShowWindow.Call(hwnd, swShow)
	procUpdateWindow.Call(hwnd)
	ready <- true

	var m msg
	for {
		ret, _, _ := procGetMessageW.Call(uintptr(unsafe.Pointer(&m)), 0, 0, 0)
		if int32(ret) <= 0 {
			break
		}
		procTranslateMessage.Call(uintptr(unsafe.Pointer(&m)))
		procDispatchMessageW.Call(uintptr(unsafe.Pointer(&m)))
	}
}

func createSegoeFont(height int32, weight int32) uintptr {
	h, _, _ := procCreateFontW.Call(
		uintptr(-height), 0, 0, 0,
		uintptr(weight),
		0, 0, 0,
		defaultCharset,
		0, 0, 0, 0,
		uintptr(unsafe.Pointer(utf16Ptr("Segoe UI"))),
	)
	return h
}

func (u *winUI) SetStatus(text string) {
	u.mu.Lock()
	ctrl := u.status
	closed := u.closed
	u.mu.Unlock()
	if closed || ctrl == 0 {
		return
	}
	procSetWindowTextW.Call(ctrl, uintptr(unsafe.Pointer(utf16Ptr(text))))
}

func (u *winUI) SetProgress(current, total int) {
	u.mu.Lock()
	ctrl := u.progress
	closed := u.closed
	wasMarquee := u.marquee
	if total <= 0 {
		u.marquee = true
	} else {
		u.marquee = false
	}
	u.mu.Unlock()

	if closed || ctrl == 0 {
		return
	}

	if total <= 0 {
		if !wasMarquee {
			style, _, _ := procGetWindowLongPtrW.Call(ctrl, gwlStyle)
			procSetWindowLongPtrW.Call(ctrl, gwlStyle, style|pbsMarquee)
			procPostMessageW.Call(ctrl, pbmSetMarquee, 1, 30)
		}
		return
	}

	if wasMarquee {
		procPostMessageW.Call(ctrl, pbmSetMarquee, 0, 0)
		style, _, _ := procGetWindowLongPtrW.Call(ctrl, gwlStyle)
		procSetWindowLongPtrW.Call(ctrl, gwlStyle, style&^uintptr(pbsMarquee))
	}

	pos := (current * 1000) / total
	if pos < 0 {
		pos = 0
	}
	if pos > 1000 {
		pos = 1000
	}
	procPostMessageW.Call(ctrl, pbmSetPos, uintptr(pos), 0)
}

func (u *winUI) ShowError(title, message string) {
	u.Close()
	procMessageBoxW.Call(
		0,
		uintptr(unsafe.Pointer(utf16Ptr(message))),
		uintptr(unsafe.Pointer(utf16Ptr(title))),
		mbOK|mbIconError|mbTopmost,
	)
}

func (u *winUI) Close() {
	u.mu.Lock()
	if u.closed {
		u.mu.Unlock()
		return
	}
	u.closed = true
	hwnd := u.hwnd
	u.mu.Unlock()

	if hwnd != 0 {
		procPostMessageW.Call(hwnd, wmClose, 0, 0)
		<-u.done
	}
}
