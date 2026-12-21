import 'dart:convert';
import 'dart:typed_data';

String decodeUtf8Fast(Uint8List bytes) =>
    utf8.decode(bytes, allowMalformed: true);
