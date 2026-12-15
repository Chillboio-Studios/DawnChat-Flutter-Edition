import 'package:window_manager/window_manager.dart';

final _listeners = <void Function(), _BlurListener>{};

void registerVoiceWindowBlur(void Function() onBlur) {
  if (_listeners.containsKey(onBlur)) return;
  final listener = _BlurListener(onBlur);
  _listeners[onBlur] = listener;
  try {
    windowManager.addListener(listener);
  } catch (_) {}
}

void unregisterVoiceWindowBlur(void Function() onBlur) {
  final listener = _listeners.remove(onBlur);
  if (listener == null) return;
  try {
    windowManager.removeListener(listener);
  } catch (_) {}
}

class _BlurListener with WindowListener {
  _BlurListener(this.onBlur);
  final void Function() onBlur;

  @override
  void onWindowBlur() => onBlur();
}
