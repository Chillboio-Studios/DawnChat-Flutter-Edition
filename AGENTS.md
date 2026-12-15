# Agent notes — DawnChat Flutter client

## Verification commands

- Analyze: `D:\flutter-sdk\bin\flutter analyze` (run in `project/`) — repo standard is 0 errors, 0 warnings. ~197 info-level lints about `material.dart` deprecation are pre-existing repo-wide noise.
- Tests: `D:\flutter-sdk\bin\flutter test` (run in `project/`).
- Flutter SDK lives at `D:\flutter-sdk` — it is NOT on PATH.

## cnativeapi Windows build patch (required for tests on Windows)

`flutter test` builds the cnativeapi native assets. Versions up to and
including 0.6.3 fail to compile `clipboard_windows.cpp` on this machine:
the project defines NOMINMAX, but the Windows SDK's `GdiplusTypes.h` uses
unqualified `min`/`max`, so compilation errors out with C3861.

Workaround — patch the pub cache after every `pub cache clean` /
cnativeapi upgrade. In
`%LOCALAPPDATA%\Pub\Cache\hosted\pub.dev\cnativeapi-<version>\cxx_impl\src\platform\windows\clipboard_windows.cpp`,
insert BEFORE the first `#include <gdiplus.h>`:

```cpp
#include <algorithm>
using std::min;
using std::max;
```

(0.6.3 already fixed the other three files that needed this in 0.6.1 —
image/drag_source/menu_winui3 — only clipboard remains. If the upstream
package ever fixes this properly, drop the patch.)

## Repo conventions

- NEVER push. All work is local commits on branch `bleeding`.
- Multiple agents share one working tree — respect file ownership
  boundaries given in task specs; never stage foreign uncommitted work.
- `metadata/port-status.md` is the honest parity tracking — update it when
  features land.
