import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

final web.TextDecoder _utf8Decoder = web.TextDecoder('utf-8');

String decodeUtf8Fast(Uint8List bytes) => _utf8Decoder.decode(bytes.toJS);
